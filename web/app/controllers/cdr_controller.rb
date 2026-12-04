# -*- encoding : utf-8 -*-
# CDRs import and rerating.
class CdrController < ApplicationController

  layout 'callc'
  before_action :check_localization
  before_action :authorize

  before_action :access_denied,
                unless: -> { admin? },
                only: [
                    :export_templates, :export_template_new, :export_template_create, :export_template_edit,
                    :export_template_update, :export_template_destroy,
                    :automatic_export_list, :automatic_export_new, :automatic_export_create, :automatic_export_edit,
                    :automatic_export_update, :automatic_export_destroy, :automatic_export_change_status,
                ]

  before_action :acc_write_access_check_for_import_templates,
                only: [
                    :import_templates, :import_template_destroy, :import_template_new, :import_template_create,
                    :import_template_edit, :import_template_update
                ]

  before_action :check_post_method, only: [
      :export_template_create, :export_template_update, :export_template_destroy,
      :automatic_export_create, :automatic_export_update, :automatic_export_destroy,
      :automatic_export_change_status, :import_template_create, :import_template_destroy
  ]

  before_action :check_if_table_is_in_databse, only: [:fix_bad_cdr]
  before_action :find_export_template, only: [
      :export_template_edit, :export_template_update, :export_template_destroy
  ]
  before_action :find_automatic_cdr_export, only: [
      :automatic_export_edit, :automatic_export_update, :automatic_export_destroy,
      :automatic_export_change_status
  ]
  before_action :build_automatic_cdr_export, only: [
      :automatic_export_new, :automatic_export_create
  ]

  before_action :find_import_template, only: [:import_template_edit, :import_template_update, :import_template_destroy]

  before_action :cdr_import_for_dispute_checker, only: [:import_csv]


  def index
    redirect_to :root
  end

  # ======== CSV IMPORT =================

  def import_csv
    step_names = [
        _('Import_CDR'),
        _('File_upload'),
        _('Column_assignment'),
        _('Column_confirmation'),
        _('Select_details'),
        _('Analysis'),
        _('Fix_clis'),
        _('Create_clis'),
        _('Assign_clis'),
        _('Import_CDR')
    ]

    @step = params[:step].try(:to_i) || 0
    @dispute = params[:dispute].try(:to_i) || 0
    @step = 0 if @step > step_names.size || @step < 0

    import_csv_page_title(@step, step_names[@step])
    @sep, @dec = Application.nice_action_session_csv(params, session, correct_owner_id)

    catch (:done) do
      step = @step
      import_csv_0 if step == 0
      import_csv_1 if step == 1
      import_csv_2 if step == 2
      if step > 2
        check_if_file_in_db
        check_if_filename_in_session
        import_csv_3 if step == 3
        if step > 3
          check_existence_of_calldate_and_billsec
          import_csv_4 if step == 4
          import_csv_5 if step == 5
          import_csv_6 if step == 6
          import_csv_7 if step == 7
          import_csv_8 if step == 8
          import_csv_9 if step == 9
        end
      end
    end
  end

  def cli_add
    @dev = Device.where(id: params[:device_id].to_i).first
    @cli = Callerid.where(id: params[:id].to_i).first

    if @dev && @cli
      @cli.update({device: @dev, added_at: Time.now})
    else
      @error = _('Device_or_Cli_not_found')
      @users = User.select("users.*, #{SqlExport.nice_user_sql}")
                   .joins('JOIN devices ON (users.id = devices.user_id)')
                   .where("hidden = 0 and devices.id > 0 AND owner_id = #{correct_owner_id}")
                   .order('nice_user ASC').group('users.id').all
    end
    render layout: false
    false
  end

  def fix_bad_cdr
    id = params[:id].to_i
    cli = params[:cli]
    calldate = params[:calldate]
    dst = params[:dst]
    billsec = params[:billsec]
    source_number = params[:src_number]
    provider_id = params[:provider_id].to_i
    @providers = current_user.load_providers({conditions: 'hidden=0'})
    session_cdr_import = session[:temp_cdr_import_csv]

    sql = "SELECT * FROM #{session_cdr_import} WHERE f_error = 1 and id = #{id}"
    MorLog.my_debug sql
    @cdr = ActiveRecord::Base.connection.select_all(sql)

    unless @cdr && @cdr.size > 0
      @error = _('CDR_not_found')
      render layout: false
      return false
    end

    imp_clid = session[:cdr_import_csv2][:imp_clid]

    if cli.to_s.match(/^[0-9]+$/).blank?
      @error = _('CLI_is_not_number')
      render layout: false
      return false
    else
      sql = "UPDATE #{session_cdr_import} SET col_#{imp_clid} = '#{cli}', col_#{session[:cdr_import_csv2][:imp_calldate]} = '#{calldate}', col_#{session[:cdr_import_csv2][:imp_billsec]} = '#{billsec}', col_#{session[:cdr_import_csv2][:imp_dst]} = '#{dst}', f_error = 0, changed = 1 #{", col_#{session[:cdr_import_csv2][:imp_provider_id]} = '#{provider_id}'" if session[:cdr_import_csv2][:imp_provider_id].to_i > -1 && provider_id > 0} WHERE f_error = 1 and id = #{id}"
      MorLog.my_debug sql
      ActiveRecord::Base.connection.execute(sql)
    end

    if Call.where({calldate: calldate, billsec: billsec, dst: dst}).first
      @error = _('CDR_exist_in_db_match_call_date_dst_src')
      render layout: false
    else
      ActiveRecord::Base.connection.execute("UPDATE #{session_cdr_import} SET col_#{imp_clid} = '#{cli}', col_#{session[:cdr_import_csv2][:imp_calldate]} = '#{calldate}', col_#{session[:cdr_import_csv2][:imp_billsec]} = '#{billsec}', col_#{session[:cdr_import_csv2][:imp_dst]} = '#{dst}', f_error = 0, changed = 1 #{", col_#{session[:cdr_import_csv2][:imp_provider_id]} = '#{provider_id}'" if session[:cdr_import_csv2][:imp_provider_id].to_i > -1 && provider_id > 0} WHERE f_error = 1 and id = #{id}")
      @cdr = ActiveRecord::Base.connection.select_all("SELECT * FROM #{session_cdr_import} WHERE f_error = 0 and id = #{id}")
      render layout: false
    end
  end

  def not_import_bad_cdr
    session_cdr_import = session[:temp_cdr_import_csv]
    params_id = params[:id].to_i
    @cdr = ActiveRecord::Base.connection.select_all("SELECT * FROM #{session_cdr_import} WHERE f_error = 1 and id = #{id} LIMIT 1")

    unless @cdr
      @error = _('CDR_not_found')
    else
      ActiveRecord::Base.connection.execute("UPDATE #{session_cdr_import} SET do_not_import = 1 WHERE f_error = 1 and id = #{params_id}")
      @cdr = ActiveRecord::Base.connection.select_all("SELECT * FROM #{session_cdr_import} WHERE do_not_import = 1 and id = #{params_id}")
    end
    render layout: false && (return false)
  end

  def bad_rows_from_csv
    @page_title = _('Bad_rows_from_CSV_file')
    params_name = params[:name]
    if ActiveRecord::Base.connection.tables.include?(params_name)
      @rows = ActiveRecord::Base.connection.select_all("SELECT * FROM #{params_name} WHERE f_error = 1")
    end

    session[:company] = Confline.get_value('Company', 0)
    render(layout: 'layouts/mor_min')
  end

  def rerating
    @step = params[:step].try(:to_i) || 1
    @page_title = _('CDR_Rerating')
    @page_icon = 'coins.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/CDR_Rerating'
    @rerating_available = BackgroundTask.available?(1)
    flash.now[:notice] = _('Background_task_not_available') unless @rerating_available

    if @step == 2 && !@rerating_available
      flash[:notice] = _('Background_task_not_available')
      (redirect_to action: :rerating) && (return false)
    end

    if @step == 2
      change_date

      if Time.zone.parse(session_from_datetime) > Time.zone.parse(session_till_datetime)
        flash[:notice] = _('Date_from_greater_thant_date_till')
        (redirect_to action: :rerating) && (return false)
      end

      # If Ghost Time Functionality active, Ghost Time field is validated.
      notice = ghost_time_validation

      unless notice.blank?
        flash[:notice] = notice
        (redirect_to action: :rerating) && (return false)
      end

      # If Ghost Time field is valid, percentage is recalculated into valid multiplier.
      params[:rerating_ghost_time_multiplier] = 1 + params[:user_ghost_time].to_d / 100

      user_ids = (params[:all_users].to_i == 1) ? [-1] : params[:users].to_s.split(',')
      user_ids.each do |user_id|
        BackgroundTask.create(
            task_id: 1,
            owner_id: current_user_id,
            created_at: Time.zone.now,
            status: 'WAITING',
            user_id: user_id,
            data1: session_from_datetime,
            data2: session_till_datetime,
            data3: @gtimes_str,
            data4: params[:reseller_users_included].to_i
        )
      end
      flash[:status] = _('bg_task_for_rerating_successfully_created')
      redirect_to controller: :functions, action: :background_tasks
    end
  end

  def export_templates
    @page_title = _('CDR_Export_Templates')
    @page_icon = 'excel.png'

    @templates = CdrExportTemplate.where(user_id: current_user_id)
  end

  def export_template_new
    @page_title = _('New_CDR_Export_Template')
    @page_icon = 'add.png'

    @template = CdrExportTemplate.new
  end

  def export_template_create
    @page_title = _('New_CDR_Export_Template')
    @page_icon = 'add.png'

    @template = CdrExportTemplate.new(
        user_id: current_user_id, name: params[:template][:name].strip, columns: params[:columns].values.join(';')
    )

    if @template.save
      flash[:status] = _('CDR_Export_Template_successfully_created')
      redirect_to action: :export_templates
    else
      flash_errors_for(_('CDR_Export_Template_was_not_created'), @template)
      render :export_template_new
    end
  end

  def export_template_edit
    @page_title = _('CDR_Export_Template_edit')
    @page_icon = 'edit.png'
  end

  def export_template_update
    @page_title = _('CDR_Export_Template_edit')
    @page_icon = 'edit.png'

    if @template.update(name: params[:template][:name].strip, columns: params[:columns].values.join(';'))
      flash[:status] = _('CDR_Export_Template_successfully_updated')
      redirect_to action: :export_templates
    else
      flash_errors_for(_('CDR_Export_Template_was_not_updated'), @template)
      render :export_template_edit
    end
  end

  def export_template_destroy
    if @template.destroy
      flash[:status] = _('CDR_Export_Template_successfully_deleted')
    else
      flash_errors_for(_('CDR_Export_Template_was_not_deleted'), @template)
    end
    redirect_to action: :export_templates
  end

  def import_templates
    @page_title, @page_icon = _('cdr_import_templates'), 'excel.png'
    @templates = CdrImportTemplate.all
  end

  def import_template_new
    @page_title, @page_icon = _('New_CDR_Import_Template'), 'add.png'
    @template = CdrImportTemplate.new
  end

  def import_template_create
    @page_title = _('New_CDR_Export_Template')

    template_param = params[:template]
    @template = CdrImportTemplate.new(name: template_param[:name].strip,
                                      column_seperator: template_param[:column_seperator],
                                      decimal_seperator: template_param[:decimal_seperator],
                                      date_format: params[:date_format],
                                      skip_n_first_lines: template_param[:skip_n_first_lines],
                                      start_time_col: template_param[:start_time_col],
                                      billsec_col: template_param[:billsec_col],
                                      dst_col: template_param[:dst_col],
                                      clid_col: template_param[:clid_col],
                                      src_name_col: template_param[:src_name_col],
                                      src_number_col: template_param[:src_number_col],
                                      duration_col: template_param[:duration_col],
                                      disposition_col: template_param[:disposition_col],
                                      accountcode_col: template_param[:accountcode_col],
                                      provider_id_col: template_param[:provider_id_col],
                                      cost_col: template_param[:cost_col],
                                      hangupcause_col: template_param[:hangupcause_col])
    import_template_create_save(@template)
  end

  def import_template_create_save(template)
    if template.save
      flash[:status] = _('CDR_Import_Template_successfully_created')
      redirect_to action: :import_templates
    else
      flash_errors_for(_('CDR_Import_Template_was_not_created'), template)
      render :import_template_new
    end
  end

  def import_template_edit
    @page_title = _('cdr_import_template_edit')
    @page_icon = 'edit.png'
  end

  def import_template_update
    template_param = params[:template]
    @template.update(name: template_param[:name].strip,
                                column_seperator: template_param[:column_seperator],
                                decimal_seperator: template_param[:decimal_seperator],
                                date_format: params[:date_format],
                                skip_n_first_lines: template_param[:skip_n_first_lines],
                                start_time_col: template_param[:start_time_col],
                                billsec_col: template_param[:billsec_col],
                                dst_col: template_param[:dst_col],
                                clid_col: template_param[:clid_col],
                                src_name_col: template_param[:src_name_col],
                                src_number_col: template_param[:src_number_col],
                                duration_col: template_param[:duration_col],
                                disposition_col: template_param[:disposition_col],
                                accountcode_col: template_param[:accountcode_col],
                                provider_id_col: template_param[:provider_id_col],
                                cost_col: template_param[:cost_col],
                                hangupcause_col: template_param[:hangupcause_col]
                                )

    import_template_update_save(@template)
  end

  def import_template_update_save(template)
    if template.save
      flash[:status] = _('CDR_Import_Template_successfully_updated')
      redirect_to action: :import_templates
    else
      flash_errors_for(_('CDR_Import_Template_was_not_updated'), template)
      render :import_template_edit
    end
  end

  def import_template_destroy
    if @template.destroy
      flash[:status] = _('CDR_Import_Template_successfully_deleted')
    else
      flash_errors_for(_('CDR_Import_Template_was_not_deleted'), @template)
    end
    redirect_to action: :import_templates
  end

  def automatic_export_list
    @page_title = _('Automatic_CDR_Export')
    @page_icon = 'excel.png'

    @automatic_cdr_exports = AutomaticCdrExport.where(user_id: current_user_id)
  end

  def automatic_export_new
    @page_title = _('New_Automatic_CDR_Export')
    @page_icon = 'add.png'
  end

  def automatic_export_create
    @page_title = _('New_Automatic_CDR_Export')
    @page_icon = 'add.png'

    @automatic_cdr_export.update_from_params(params)

    if @automatic_cdr_export.save
      flash[:status] = _('Automatic_CDR_Export_successfully_created')
      redirect_to action: :automatic_export_list
    else
      flash_errors_for(_('Automatic_CDR_Export_was_not_created'), @automatic_cdr_export)
      render :automatic_export_new
    end
  end

  def automatic_export_edit
    @page_title = _('Automatic_CDR_Export_Edit')
    @page_icon = 'edit.png'
  end

  def automatic_export_update
    @page_title = _('Automatic_CDR_Export_Edit')
    @page_icon = 'edit.png'

    @automatic_cdr_export.update_from_params(params)

    if @automatic_cdr_export.save
      flash[:status] = _('Automatic_CDR_Export_successfully_updated')
      redirect_to action: :automatic_export_list
    else
      flash_errors_for(_('Automatic_CDR_Export_was_not_updated'), @automatic_cdr_export)
      render :automatic_export_edit
    end
  end

  def automatic_export_destroy
    if @automatic_cdr_export.destroy
      flash[:status] = _('Automatic_CDR_Export_successfully_deleted')
    else
      dont_be_so_smart
    end
    redirect_to action: :automatic_export_list
  end

  def automatic_export_change_status
    flash[:status] = @automatic_cdr_export.change_active_status == 1 ? _('Automatic_CDR_Export_enabled') : _('Automatic_CDR_Export_disabled')
    redirect_to action: :automatic_export_list
  end

  private

  def cdr_import_for_dispute_checker
    return unless params[:step].present?
    flash[:dispute_id_cdr_import] = dispute_id_cdr_import = flash[:dispute_id_cdr_import].to_i

    if dispute_id_cdr_import > 0 && DisputedCdr.where(dispute_id: dispute_id_cdr_import).first.present?
      flash[:notice] = _('CDR_Import_cannot_be_imported_more_than_once_for_same_CDR_Dispute')
      redirect_to(controller: :cdr_disputes, action: :list) && (return false)
    end
  end

  def find_export_template
    @template = CdrExportTemplate.where(id: params[:id], user_id: current_user_id).first
    return if @template
    flash[:notice] = _('CDR_Export_Template_was_not_found')
    redirect_to(action: :export_templates) && (return false)
  end

  def find_automatic_cdr_export
    @automatic_cdr_export = AutomaticCdrExport.where(id: params[:id], user_id: current_user_id).first
    return if @automatic_cdr_export
    flash[:notice] = _('Automatic_CDR_Export_was_not_found')
    redirect_to(action: :automatic_export_list) && (return false)
  end

  def build_automatic_cdr_export
    @automatic_cdr_export = AutomaticCdrExport.build_new(current_user)
  end

  def find_import_template
    @template = CdrImportTemplate.where(id: params[:id]).first
    return if @template
    flash[:notice] = _('CDR_Import_Template_was_not_found')
    redirect_to(action: :import_templates) && (return false)
  end

  def check_dublcate_columns(no_dublicates)
    params_columns = params[:columns]
    no_dublicates ? @template.set_nice_columns(params_columns) : @columns = params_columns
    @template.errors.add(:dublicate, _('Column_can_only_be_used_once')) unless no_dublicates
  end

  def import_csv_0
    @cdr_import_templates = CdrImportTemplate.all
    my_debug_time '**********import CDR ************************'
    my_debug_time 'step 0'
    session.merge!({
                       cdr_import_csv: nil,
                       temp_cdr_import_csv: nil,
                       import_csv_cdr_import_csv_options: nil,
                       file_lines: 0,
                       cdrs_import: nil
                   })
  end

  def import_csv_1
    my_debug_time 'step 1'
    session[:temp_cdr_import_csv] = {
        temp_cdr_import_csv: nil,
        cdr_import_csv: nil,
        cdrs_import: nil
    }
    if params[:file]
      @file = params[:file]
      if @file.size > 0
        if [:original_filename, :read, :rewind].any? { |action| !@file.respond_to?(action) }
          flash[:notice] = _('Please_select_file')
          redirect_to action: :import_csv, step: 0
          throw :done
        end
        if get_file_ext(@file.original_filename, 'csv').blank?
          @file.original_filename
          flash[:notice] = _('Please_select_CSV_file')
          redirect_to action: :import_csv, step: 0
          throw :done
        end
        @file.rewind
        encoding_hash = {invalid: :replace, undef: :replace, replace: '?'}
        file = @file.read.force_encoding('UTF-8').encode('UTF-8', encoding_hash)
        session.merge!({
                           cdr_file_size: file.size,
                           temp_cdr_import_csv: CsvImportDb.save_file('_crd_', file)
                       })

        session[:temp_cdr_import_csv] = CsvImportDb.save_file('_crd_', file)
        flash[:status] = _('File_downloaded')
        cdr_import_id = params[:cdr_import_id]
        if cdr_import_id && cdr_import_id.to_i > 0
          # Using CDR template
          import_csv_with_template
        else
          redirect_to(action: :import_csv, step: 2)
          throw :done
        end
      else
        session[:temp_cdr_import_csv] = nil
        flash[:notice] = _('Please_select_file')
        redirect_to(action: :import_csv, step: 0)
        throw :done
      end
    else
      session[:temp_cdr_import_csv] = nil
      flash[:notice] = _('Please_upload_file')
      redirect_to(action: :import_csv, step: 0)
      throw :done
    end
  end

  def import_csv_with_template
    template = CdrImportTemplate.where(id: params[:cdr_import_id].to_i).first
    path = "/tmp/#{session[:temp_cdr_import_csv]}.csv"
    @fl = CsvImportDb.head_of_file(path, 1).join('').to_s.split(template.column_seperator)
    file = CsvImportDb.head_of_file(path, 20).join
    save_file_in_session(file, template, @fl)
    @options = template.import_options(session[:cdr_import_csv])
    @options.merge!(
        file: file,
        file_lines: session[:file_lines]
    )
    session[:cdr_import_csv2] = @options
    redirect_csv_template(template)
  end

  def save_file_in_session(file, template, fl)
    temp_cdr_import_csv = session[:temp_cdr_import_csv]
    columns = default_colums
    columns[:lines_to_skip] = template.skip_n_first_lines.to_i
    session[:file] = file
    session[:cdr_import_csv] = CsvImportDb.load_csv_into_db(
        temp_cdr_import_csv, template.column_seperator,
        template.decimal_seperator, fl, nil, columns)
    file_lines_sql = "SELECT COUNT(*) FROM #{temp_cdr_import_csv}"
    session[:file_lines] = ActiveRecord::Base.connection.select_value(file_lines_sql)
  end

  def redirect_csv_template(template)
    redirect_to(action: 'import_csv', step: 3, calldate_id: template.start_time_col,
                billsec_id: template.billsec_col, dst_id: template.dst_col,
                create_from_template: true)
    flash[:status] = _('Columns_assigned')
  end

  def import_csv_2
    temp_cdr_import_csv = session[:temp_cdr_import_csv]
    my_debug_time 'step 2'
    my_debug_time 'use : ' + temp_cdr_import_csv.to_s
    if temp_cdr_import_csv
      file = CsvImportDb.head_of_file("/tmp/#{temp_cdr_import_csv}.csv", 20).join
      session[:file] = file
      if check_csv_file_seperators(file, 2, 2, line: 0)
        @fl = CsvImportDb.head_of_file("/tmp/#{temp_cdr_import_csv}.csv", 1).join.split(@sep)
        begin
          session[:cdr_import_csv] = CsvImportDb.load_csv_into_db(temp_cdr_import_csv, @sep, @dec, @fl, nil, default_colums, false)
          session[:file_lines] = ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM #{temp_cdr_import_csv}")
        rescue => exception
          MorLog.log_exception(exception, Time.zone.now.to_i, params[:controller], params[:action])
          session[:import_csv_cdr_import_csv_options] = {sep: @sep, dec: @dec}
          session[:file] = File.open("/tmp/#{temp_cdr_import_csv}.csv", 'rb').read
          CsvImportDb.clean_after_import(temp_cdr_import_csv)
          session[:temp_cdr_import_csv] = nil
          redirect_to(action: 'import_csv', step: 2)
          throw :done
        end
        flash[:status] = _('File_uploaded') unless flash[:notice]
      end
    else
      session[:cdr_import_csv] = nil
      flash[:notice] = _('Please_upload_file')
      redirect_to(action: 'import_csv', step: 1)
      throw :done
    end
  end

  def check_if_file_in_db
    return if ActiveRecord::Base.connection.tables.include?(session[:temp_cdr_import_csv])
    flash[:notice] = _('Please_upload_file')
    redirect_to(action: 'import_csv', step: 0)
    throw :done
  end

  def check_if_filename_in_session
    return if session[:cdr_import_csv]
    flash[:notice] = _('Zero_file')
    redirect_to controller: :tariffs, action: :list
    throw :done
  end

  def import_csv_3
    check_template_name
    my_debug_time 'step 3'
    if params[:calldate_id] && params[:billsec_id] &&
       params[:calldate_id].to_i >= 0 && params[:billsec_id].to_i >= 0
      sql = "SELECT COUNT(*) FROM #{session[:temp_cdr_import_csv]}"
      file_lines = ActiveRecord::Base.connection.select_value(sql)
      date_format = Confline.get_value('Date_format', correct_owner_id).to_s
      unless params[:create_from_template]
        save_template = params[:save_template]
        session[:cdr_import_csv2] = @options = {
            imp_calldate: (params[:calldate_id].try(:to_i) || -1),
            imp_date: -1,
            imp_time: -1,
            imp_clid: (params[:clid_id].try(:to_i) || -1),
            imp_src_name: (params[:src_name_id].try(:to_i) || -1),
            imp_src_number: (params[:src_number_id].try(:to_i) || -1),
            imp_dst: (params[:dst_id].try(:to_i) || -1),
            imp_duration: (params[:duration_id].try(:to_i) || -1),
            imp_billsec: (params[:billsec_id].try(:to_i) || -1),
            imp_disposition: (params[:disposition_id].try(:to_i) || -1),
            imp_accountcode: (params[:accountcode_id].try(:to_i) || -1),
            imp_provider_id: (params[:provider_id].try(:to_i) || -1),
            sep: @sep,
            dec: @dec,
            file: session[:file],
            file_lines: file_lines,
            template_name: params[:template_name],
            save_template: save_template,
            date_format: date_format.blank? ? '%Y-%m-%d %H:%M:%S' : date_format,
            imp_hangup_cause: (params[:hangupcause].try(:to_i) || -1)
        }
        create_template_from_import(@options) if save_template.present?
        session[:cdr_import_csv2] = @options
      else
        cdr_import_session = session[:cdr_import_csv2]
        @sep = cdr_import_session[:sep]
        @dec = cdr_import_session[:dec]
      end
      flash[:status] = _('Columns_assigned')
    else
      flash[:notice] = _('Please_Select_Columns')
      redirect_to(action: 'import_csv', step: 2)
      throw :done
    end
  end

  def create_template_from_import(options)
    CdrImportTemplate.create(name: options[:template_name].strip,
                             column_seperator: options[:sep],
                             decimal_seperator: options[:dec],
                             date_format: Confline.get_value('Date_format', correct_owner_id).to_s,
                             start_time_col: options[:imp_calldate],
                             billsec_col: options[:imp_billsec],
                             dst_col: options[:imp_dst],
                             clid_col: options[:imp_clid],
                             src_name_col: options[:imp_src_name],
                             src_number_col: options[:imp_src_number],
                             duration_col: options[:imp_duration],
                             disposition_col: options[:imp_disposition],
                             accountcode_col: options[:imp_accountcode],
                             provider_id_col: options[:imp_provider_id],
                             hangupcause_col: options[:imp_hangup_cause]
                            )
  end

  def check_existence_of_calldate_and_billsec
    csv = session[:cdr_import_csv2]
    calldate = csv.try(:[], :imp_calldate)
    billsec = csv.try(:[], :imp_billsec)
    if !calldate || !billsec
      flash[:notice] = _('Please_Select_Columns')
      redirect_to action: :import_csv, step: '2'
      throw :done
    end
  end

  def import_csv_4
    my_debug_time 'step 4'
    dispute_id_cdr_import = flash[:dispute_id_cdr_import].to_i
    if dispute_id_cdr_import > 0
      DisputedCdr.import_from_temp_csv_cdr_table(dispute_id_cdr_import, session[:temp_cdr_import_csv], session[:cdr_import_csv2])
      flash[:status] = _('CDR_Import_for_Dispute_status').gsub('|:Web_Dir:|', Web_Dir)
      redirect_to(controller: :cdr_disputes, action: :list) && (return false)
    else
      @users = User.select("users.*, #{SqlExport.nice_user_sql}")
                   .joins('LEFT JOIN devices ON (users.id = devices.user_id)')
                   .where("hidden = 0 AND owner_id = #{correct_owner_id} AND usertype = 'user'")
                   .order('nice_user ASC').group('users.id').all
      @providers = current_user.load_providers({conditions: 'hidden=0'})
      if !@providers || @providers.size.to_i < 1
        flash[:notice] = _('No_Providers')
        redirect_to action: :import_csv, step: 0
        throw :done
      end
    end
  end

  # check how many destinations and should we create new ones?
  def import_csv_5
    my_debug_time 'step 5'
    @new_step = 6
    imp_provider_id = session[:cdr_import_csv2][:imp_provider_id]
    params[:provider] = imp_provider_id if imp_provider_id.to_i > -1
    session[:cdr_import_csv2].merge!({
                                         import_type: params[:import_type].to_i,
                                         import_provider: params[:provider].to_i
                                     })
    unless params[:provider]
      flash[:notice] = _('Please_select_Provider')
      redirect_to action: :import_csv, step: 4
      throw :done
    end
    if session[:cdr_import_csv2][:import_type].to_i == 0
      session[:cdr_import_csv2].merge!({
                                           import_user: params[:user].to_i,
                                           import_device: params[:device_id].to_i
                                       })
      if User.where(id: params[:user]).first && Device.where(id: params[:device_id]).first
        @cdr_analize = Call.analize_cdr_import(session[:temp_cdr_import_csv], session[:cdr_import_csv2])
        @new_step = 9
        @cdr_analize[:file_lines] = session[:cdr_import_csv2][:file_lines]
        session[:cdr_analize] = @cdr_analize
      else
        flash[:notice] = _('User_and_Device_is_bad')
        redirect_to action: :import_csv, step: 4
        throw :done
      end
    else
      if session[:cdr_import_csv2][:imp_clid].to_i == -1
        flash[:notice] = _('Please_select_CLID_column')
        redirect_to action: :import_csv, step: 2
        throw :done
      end
      session[:cdr_import_csv2][:create_callerid] = params[:create_callerid].to_i
      @cdr_analize = Call.analize_cdr_import(session[:temp_cdr_import_csv], session[:cdr_import_csv2])
      @new_step = 9 if @cdr_analize[:bad_clis].to_i == 0 && @cdr_analize[:new_clis_to_create].to_i == 0
      flash[:status] = _('Analysis_completed')
      @cdr_analize[:file_lines] = session[:cdr_import_csv2][:file_lines]
      session[:cdr_analize] = @cdr_analize
    end
  end

  # fix bad cdrs
  def import_csv_6
    my_debug_time 'step 6'
    @cdr_analize = session[:cdr_analize]
    @cdr_analize[:file_lines] = session[:cdr_import_csv2][:file_lines]
    @options = session[:cdrs_import] || {}
    # search

    @options[:page] = params[:page].try(:to_i) || @options[:page] || 1
    @options[:hide] = params[:hide_error].try(:to_i) || @options[:hide] || 0

    cond = @options[:hide].to_i > 0 ? ' AND nice_error != 2' : ''

    @providers = current_user.load_providers({conditions: 'hidden=0'})
    sql = "SELECT COUNT(*) FROM #{session[:temp_cdr_import_csv]} WHERE f_error = 1 #{cond }"
    total = ActiveRecord::Base.connection.select_value(sql).to_d
    fpage, @total_pages, @options = Application.pages_validator(session, @options, total, params[:page])
    import_cdrs_sql = "SELECT * FROM #{session[:temp_cdr_import_csv]} WHERE " +
                      "f_error = 1 #{cond } LIMIT #{fpage}, #{session[:items_per_page]}"
    @import_cdrs = ActiveRecord::Base.connection.select_all(import_cdrs_sql)
    @next_step = session[:cdr_import_csv2][:create_callerid].to_i == 0 ? 9 : 7
  end

  # create clis
  def import_csv_7
    session_cdr_import_2 = session[:cdr_import_csv2]
    session_temp_cdr_import_csv = session[:temp_cdr_import_csv]
    if session_cdr_import_2[:create_callerid].to_i == 1
      my_debug_time 'step 7'
      @cdr_analize = Call.analize_cdr_import(session_temp_cdr_import_csv, session_cdr_import_2)
      cclid = Callerid.create_from_csv(session_temp_cdr_import_csv, session_cdr_import_2)
      flash[:status] = _('Create_clis') + ': ' + cclid.to_i.to_s
    else
      dont_be_so_smart
      redirect_to(action: 'import_csv', step: 6)
      throw :done
    end
  end

  # assigne clis
  def import_csv_8
    my_debug_time 'step 8'
    session[:cdr_import_csv2][:step] = 8
    @options = session[:cdrs_import2] || {}
    # search
    @options[:page] = params[:page].try(:to_i) || @options[:page] || 1

    @cdr_analize = Call.analize_cdr_import(session[:temp_cdr_import_csv], session[:cdr_import_csv2])

    total = Callerid.where(device_id: -1).to_a.size.to_d
    fpage, @total_pages, @options = Application.pages_validator(session, @options, total, params[:page])
    @clis = Callerid.where(device_id: -1).offset(fpage).limit(session[:items_per_page]).all

    @users = User.select("users.*, #{SqlExport.nice_user_sql}")
                 .joins('JOIN devices ON (users.id = devices.user_id)')
                 .where("hidden = 0 and devices.id > 0 AND owner_id = #{correct_owner_id}")
                 .order('nice_user ASC').group('users.id')
  end

  def import_csv_page_title(step, step_name)
    space = '&nbsp;&nbsp;&nbsp;-&nbsp;&nbsp;&nbsp;'
    @page_title = _('Import_CSV') + space + _('Step') + ': ' + step.to_s + space + step_name
    @page_icon = 'excel.png'
  end

  # create cdrs with user and device
  def import_csv_9
    my_debug_time 'step 9'
    start_time = Time.zone.now
    @cdr_analize = Call.analize_cdr_import(session[:temp_cdr_import_csv], session[:cdr_import_csv2])
    begin
      @total_cdrs, @errors = Call.insert_cdrs_from_csv(session[:temp_cdr_import_csv], session[:cdr_import_csv2])
      flash[:status] = _('Import_completed')
      session[:temp_cdr_import_csv] = nil
      @run_time = Time.zone.now - start_time
      MorLog.my_debug Time.zone.now - start_time
    rescue => exception
      flash[:notice] = _('Error')
      MorLog.log_exception(exception, Time.zone.now, 'CDR', 'csv_import')
    end
  end

  def ghost_time_validation
    gtimes = %w(user_ghost_time reseller_ghost_time)
    return _('Ghost_time_numerical') unless gtimes.all? { |key| params[key] =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ }
    return _('Ghost_time_between') unless gtimes.all? { |key| params[key].to_f.between? -100, 200 }
    @gtimes_str = params.select { |key, _| gtimes.include? key }
                        .map { |_, val| val.to_s.strip }.join('|')
                        .gsub(/[\,\.\;]/, '.')
    nil
  end

  def check_if_table_is_in_databse
    return if ActiveRecord::Base.connection.tables.include?(session[:temp_cdr_import_csv])
    @error = _('CDR_not_found')
    redirect_to layout: false
    false
  end

  def check_template_name
    my_debug_time 'step 3'
    return unless params[:save_template]
    template_name = params[:template_name]
    if template_name.blank?
      flash[:notice] = _('Name_cannot_be_blank')
      redirect_to(action: :import_csv, step: 2) && (return false)
    elsif CdrImportTemplate.where(name: template_name).any?
      flash[:notice] = _('Name_must_be_unique')
      redirect_to(action: :import_csv, step: 2) && (return false)
    end
  end

  def default_colums
    {
        colums: [
            {name: 'f_error', type: 'INT(4)', default: 0},
            {name: 'nice_error', type: 'INT(4)', default: 0},
            {name: 'do_not_import', type: 'INT(4)', default: 0},
            {name: 'changed', type: 'INT(4)', default: 0},
            {name: 'not_found_in_db', type: 'INT(4)', default: 0},
            {name: 'owner_id', type: 'INT(11)', default: 0},
            {name: 'id', type: 'INT(11)', inscrement: ' NOT NULL auto_increment '}
        ]
    }
  end

  def acc_write_access_check_for_import_templates
    return if accountant_can_write?('manage_disputes') || admin?
    flash[:notice] = accountant? ? _('You_are_not_authorized_to_view_this_page') : _('Dont_be_so_smart')
    redirect_to(:root) && (return false)
  end
end
