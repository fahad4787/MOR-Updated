# -*- encoding: utf-8 -*-

# Modules provides a generic csv import functionality
module CsvImportHelper
  class << self
    # Rewinds, encodes, and downloads a CSV file
    # +return+:: nil when the file is invalid
    # +return+:: {size, file_name, file_path} on success
    def upload_csv(file)
      file = prepare_file(file)
      return unless file

      # Meta information about the uploaded file
      download_file(file).merge(size: file.size)
    end

    # Sets entity specific import specific attributes
    #   such as entity attributes
    # +attrs+:: atributes on an imported entity
    def setup(attrs)
      {attributes: attrs}
    end

    # Rewinds and encodes a file (prepares for reading)
    # +return+:: nil when the file is invalid
    # +return+:: rewound and encoded file on success
    def prepare_file(file)
      return unless valid_file?(file)

      file.rewind
      file.read.force_encoding('UTF-8')
          .encode('UTF-8', invalid: :replace, undef: :replace, replace: '?')
    end

    # Downloads a file form ActionDispatch and stores in in /tmp
    # +return+:: nil when the file is invalid
    # +return+:: {file_name, file_path} on success
    def download_file(file)
      file_name = CsvImportDb.save_file('did', file)

      # Clean file from windows line endings \r
      system("sed -i 's/\r//' /tmp/#{file_name}.csv")

      {file_name: file_name, file_path: "/tmp/#{file_name}.csv"}
    end

    # Checks if a file has a csv extension and a text/csv content type
    def valid_file?(file)
      file.try(:original_filename).to_s.split('.').last == 'csv'
    end

    # Samples +lines+ number of lines from a file at +file_path+
    # +return+:: string of joined lines on success
    def sample(file_path, lines)
      sample = CsvImportDb.head_of_file(file_path, lines).join
      sample == 'ERROR : no file found' ? '' : sample
    end

    def steps
      %w(
        file_upload separator_selection column_assigment
        column_confirmation analysis import
      )
    end

    # Checks if a given step is within allowed step range
    def validate_step(step)
      step = step.to_i
      step = step > steps.size - 1 || step < 0 ? 0 : step
      [step, steps[step]]
    end

    # Counts rows in a DB uploaded CSV file
    # +return+"" number of lines (0 when not found in a DB)
    def line_count(file_name)
      return 0 unless file_on_db?(file_name)
      ActiveRecord::Base.connection.select_value(
        "SELECT COUNT(*) FROM #{file_name}"
      )
    end

    # Checks if a file is uploaded on a DB
    def file_on_db?(file_name)
      ActiveRecord::Base.connection.tables.include?(file_name)
    end

    # Forms a list additional columns for CSV import
    # +return+:: hash with extra columns used for import (errors, id, etc.)
    def extra_cols
      {
        colums: [
          {name: 'f_error', type: 'INT(4)', default: 0},
          {name: 'nice_error', type: 'INT(4)', default: 0},
          {name: 'do_not_import', type: 'INT(4)', default: 0},
          {name: 'changed', type: 'INT(4)', default: 0},
          {name: 'not_found_in_db', type: 'INT(4)', default: 0},
          {name: 'owner_id', type: 'INT(11)', default: 0},
          {
            name: 'id', type: 'INT(11)',
            inscrement: ' NOT NULL AUTO_INCREMENT '
          }
        ]
      }
    end

    # Stores a file in a DB
    # +return+:: {table_name, first_line, line_count}
    def load_in_db(fname, fpath, sep, dec)
      return if file_on_db?(fname)

      sep = sep.blank? ? ',' : sep
      dec = dec.blank? ? '.' : dec

      fline = sample(fpath, 1).split(sep)
      tname = CsvImportDb.load_csv_into_db(
        fname, sep, dec, fline, nil, extra_cols, false
      )

      return unless file_on_db?(fname)

      # Meta data with DB upload information
      {
        table_name: tname, sample: sample(fpath, 5),
        line_count: line_count(fname), first_line: fline,
        sep: sep, dec: dec
      }
    rescue => error
      MorLog.my_debug("Error in CSV DB upload: #{error}")
      cleanup(fname)
      nil
    end

    # Adds index on a given column in a tmp table
    # +tname+:: tmp table name
    # +col_id+:: column id
    def add_index(tname, col_id)
      return unless file_on_db?(tname)
      return if ActiveRecord::Base::connection.index_exists?(
                  tname, "col_#{col_id}", name: "col_#{col_id}_index"
                )

      ActiveRecord::Base.connection.execute("
        CREATE INDEX col_#{col_id}_index
        ON #{tname}(col_#{col_id})
      ")
    end

    # Drops a tmp table and remove a file
    def cleanup(tname)
      return unless file_on_db?(tname)
      CsvImportDb.clean_after_import(tname)
    end

    # Tries to determine a decimal separator from an array of rows
    # +file+:: file as an array of rows
    # +col_sep+:: a column separator for csv
    def find_decimal_separator(file, col_sep)
      return unless file

      seps = []
      file[0..4].each do |row|
        seps +=
          row.gsub(/[\s"']+/, '')
             .split(col_sep)
             .select { |col| col =~ /\A[\+\-]?\d*[^\d]\d+?\z/ }
             .map { |dec_col| dec_col.gsub(/[\d+\+\-]/, '') }
      end

      sep = seps.max_by { |sep| seps.count(sep) }
      sep.blank? ? nil : sep
    end
  end
end
