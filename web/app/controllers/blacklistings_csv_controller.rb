# Controller in charge of Blaclisting
# CSV import
class BlacklistingsCsvController < ApplicationController
  layout 'callc'
  before_action :access_denied, if: -> { !(admin? || !accountant?) }

  def search_params(params)
    @options[:search] ||= {}
    %i(number score).each do |key|
      param_key = params[key]
      if param_key
        @options[:show_clear] = true
        @options[:search][key] = param_key
      end
    end
    clear_search if params[:clear].to_i == 1
  end

  def clear_search
    @options[:show_clear] = false
    @options[:search] = {}
  end

  def page_number_params
    params_page = params[:page]
    params_page ? @options[:page] =
      params_page.to_i : (@options[:page] = 1 unless @options[:page])
  end

  def order_params
    order_desc = params[:order_desc]
    order_desc ? @options[:order_desc] =
    order_desc.to_i :
    (@options[:order_desc] = 0 unless @options[:order_desc])
  end

  def order_by_params
    order_by = params[:order_by]
    order_by ? @options[:order_by] =
    order_by.to_s :
    (@options[:order_by] = 'value' unless @options[:order_by])
  end

  def check_if_file_in_db
    unless ActiveRecord::Base.connection.tables
           .include?(session[:temp_numbers_import_csv])
      flash[:notice] = _('Please_upload_file')
      redirect_to action: :number_import, step: 0
      throw :done
    end
  end

  def check_if_filename_in_session
    unless session[:numbers_import_csv]
      flash[:notice] = _('Zero_file')
      redirect_to controller: 'tariffs', action: 'list'
      throw :done
    end
  end

  def import_csv_zero
    my_debug_time '**********import Source Blacklisting numbers ***************'
    my_debug_time 'step 0'
    session.merge!(
      numbers_import_csv: nil,
      temp_numbers_import_csv: nil,
      import_csv_numbers_import_csv_options: nil,
      file_lines: 0,
      numbers_import: nil
    )
  end

  def import_csv_one
    my_debug_time 'step 1'
    session[:temp_numbers_import_csv] = {
      temp_numbers_import_csv: nil,
      numbers_import_csv: nil,
      numbers_import: nil
    }

    params_file = params[:file]
    if params_file
      @file = params_file
      if @file.size > 0
        import_csv_1_file_configuration(@file)
      else
        import_csv_1_select_file
      end
    else
      session[:temp_numbers_import_csv] = nil
      flash[:notice] = _('Please_upload_file')
      redirect_to(action: :number_import, step: 0)
      throw :done
    end
  end

  def import_csv_1_select_file
    session[:temp_numbers_import_csv] = nil
    flash[:notice] = _('Please_select_file')
    redirect_to(action: :number_import, step: 0)
    throw :done
  end

  def import_csv_1_file_configuration(real_file)
    unless get_file_ext(real_file.original_filename, 'csv')
      flash[:notice] = _('Please_select_CSV_file')
      redirect_to(action: :number_import, step: 0)
      throw :done
    end
    real_file.rewind
    encoding_hash = { invalid: :replace, undef: :replace, replace: '?' }
    file = real_file.read.force_encoding('UTF-8').encode('UTF-8', encoding_hash)
    session.merge!(
      numbers_file_size:  file.size,
      temp_numbers_import_csv: CsvImportDb.save_file('_crd_', file)
    )
    flash[:status] = _('File_downloaded')
    redirect_to(action: :number_import, step: 2)
    throw :done
  end

  def import_csv_two
    temp_numbers_import_csv = session[:temp_numbers_import_csv]
    my_debug_time 'step 2'
    my_debug_time "use : #{temp_numbers_import_csv}"
    if temp_numbers_import_csv
      file = CsvImportDb.head_of_file("/tmp/#{temp_numbers_import_csv}.csv", 20)
             .join
      session[:file] = file
      if check_csv_file_seperators(file, 2, 2, line: 0)
        @fl = CsvImportDb.head_of_file("/tmp/#{temp_numbers_import_csv}.csv", 1)
              .join.split(@sep)
        begin
          colums = {
            colums: [
              { name: 'f_error', type: 'INT(4)', default: 0 },
              { name: 'nice_error', type: 'INT(4)', default: 0 },
              { name: 'do_not_import', type: 'INT(4)', default: 0 },
              { name: 'changed', type: 'INT(4)', default: 0 },
              { name: 'not_found_in_db', type: 'INT(4)', default: 0 },
              { name: 'owner_id', type: 'INT(11)', default: 0 },
              { name: 'id', type: 'INT(11)',
                inscrement: ' NOT NULL auto_increment ' }
            ]
          }
          import_csv_2_session(temp_numbers_import_csv, colums)
        rescue => error
          MorLog.log_exception(error, Time.now.to_i, params[:controller],
                               params[:action])
          import_csv_2_exeption(temp_numbers_import_csv)
          redirect_to action: 'number_import', step: 2
          throw :done
        end
        flash[:status] = _('File_uploaded') unless flash[:notice]
      end
    else
      session[:numbers_import_csv] = nil
      flash[:notice] = _('Please_upload_file')
      redirect_to(action: :number_import, step: 1)
      throw :done
    end
  end

  def import_csv_2_session(temp_numbers_import_csv, colums)
    session[:numbers_import_csv] =
      CsvImportDb.load_csv_into_db(temp_numbers_import_csv,
                  @sep, @dec, @fl, nil, colums, false)
    session[:file_lines] = ActiveRecord::Base.connection
                           .select_value("SELECT COUNT(*)
                           FROM #{temp_numbers_import_csv}")
  end

  def import_csv_2_exeption(temp_numbers_import_csv)
    session[:import_csv_numbers_import_csv_options] = { sep: @sep, dec: @dec }
    session[:file] = File.open("/tmp/#{temp_numbers_import_csv}.csv", 'rb').read
    CsvImportDb.clean_after_import(temp_numbers_import_csv)
    session[:temp_numbers_import_csv] = nil
  end

  def import_csv_three
    my_debug_time 'step 3'
    number_param = params[:number]
    score_param = params[:score]
    if number_param && score_param
      sql = "SELECT COUNT(*) FROM #{session[:temp_numbers_import_csv]}"
      file_lines = ActiveRecord::Base.connection.select_value(sql)
      session[:numbers_import_csv2] = @options = {
        imp_number: (number_param.try(:to_i) || -1),
        imp_score: (score_param.try(:to_i) || -1),
        sep: @sep,
        dec: @dec,
        file: session[:file],
        file_lines: file_lines
      }
      flash[:status] = _('Columns_assigned')
    else
      flash[:notice] = _('Please_Select_Columns')
      redirect_to(action: :number_import, step: 2)
      throw :done
    end
  end

  def check_existence_of_number_and_score
    csv = session[:numbers_import_csv2]
    number = csv.try(:[], :imp_number)
    score = csv.try(:[], :imp_score)
    unless number && score
      flash[:notice] = _('Please_Select_Columns')
      redirect_to action: :number_import, step: '2'
      throw :done
    end
  end

  def import_csv_four(type)
    my_debug_time 'step 4'
    session_number_import = session[:numbers_import_csv2]
    temp_number_import_csv = session[:temp_numbers_import_csv]
    @numbers_analize = if type == 'source'
                         BlSrcScoring.analize_number_import(temp_number_import_csv, session_number_import)
                       else
                         BlDstScoring.analize_number_import(temp_number_import_csv, session_number_import)
                       end
    session[:numbers_analize] = @numbers_analize
  end

  def import_csv_five(type)
    my_debug_time 'step 5'
    start_time = Time.now
    @card_analize = session[:card_analize]
    @run_time = 0
    session_number_import = session[:numbers_import_csv2]
    temp_number_import_csv = session[:temp_numbers_import_csv]
    type_source = type == 'source'

    begin
      @total_cards, @errors = if type_source
                                BlSrcScoring.create_from_csv(temp_number_import_csv, session_number_import)
                              else
                                BlDstScoring.create_from_csv(temp_number_import_csv, session_number_import)
                              end
      flash[:status] = _('Import_completed')
      session[:temp_numbers_import_csv] = nil
      @run_time = Time.now - start_time
      rescue => error
        flash[:notice] = _('Error')
        MorLog.log_exception(error, Time.now, 'Numbers', 'csv_import')
      end
      if type_source
        redirect_to(action: :source_number_list)
      else
        redirect_to(action: :destination_number_list)
      end
      false
  end
end
