# Controller in charge of destiantion
# prefix and number Dynamic blacklisting
# !!! methods like page_number_params, order_params, order_by_params
# search_params, check_if_file_in_db, check_if_filename_in_session
# import_csv_zero, import_csv_one, import_csv_two, import_csv_three
# check_existence_of_number_and_score, import_csv_four,
# import_csv_five are in blacklisting_csv_controller.rb
class DestinationBlacklistingsController < BlacklistingsCsvController
  layout 'callc'

  before_action :access_denied, if: -> { !(admin? || accountant?) }
  before_action :find_number, only: [:number_destroy, :number_edit,
                                     :number_update]
  before_action :find_prefix, only: [:dst_prefix_destroy, :prefix_edit,
                                     :prefix_update]
  before_action :acc_can_read?, if: :accountant?, only: [:destination_number_list, :destination_prefix_list]
  before_action :acc_can_write?, if: :accountant? , only: [:number_import, :prefix_add, :prefix_update,
      :prefix_edit, :dst_prefix_destroy, :destroy_all_prefix, :number_add, :destroy_all_numbers,
      :number_destroy, :number_edit, :number_update]

  before_action :ma_active?, only: [:destination_number_list, :number_import, :destination_prefix_list]

  def destination_number_list
    @page_title = _('Destination_dst')
    @page_icon = 'details.png'
    @help_link =
      'http://wiki.kolmisoft.com/index.php/Dynamic_Blacklist_Functionality'

    @options = session[:number_dst_list] || {}
    search_params(params)
    numbers = BlDstScoring.all_numbers(@options)
    page_params(numbers)
    order_by = numbers_order_by(@options)
    @options[:fpage] = @fpage
    @numbers = BlDstScoring.find_by_search(@options,
                                           session[:items_per_page], order_by)
    session[:number_dst_list] = @options
  end

  def page_params(numbers)
    page_number_params
    order_params
    order_by_params
    # page params
    @total_numbers_size = numbers.size
    session_items_per_page = session[:items_per_page]
    @total_pages = (@total_numbers_size.to_d / session_items_per_page.to_d).ceil
    total_pages_number = @total_pages.to_i
    @options[:page] = @total_pages if
      @options[:page].to_i > total_pages_number && total_pages_number > 0
    @page = @options[:page]
    @fpage = ((@options[:page] - 1) * session_items_per_page).to_i
  end

  def numbers_order_by(options)
    order_by_option = options[:order_by].to_s.strip
    order_cols = %w(value score)
    order_by = order_cols.include?(order_by_option) ? order_by_option : 'id'

    if order_by != ''
      order_by << (options[:order_desc].to_i == 0 ? ' ASC' : ' DESC')
    end

    order_by
  end

  def number_destroy
    @number.destroy ? flash[:status] = _('number_successfully_deleted') :
      flash_errors_for(_('number_was_not_deleted'), @number)
    redirect_to(action: :destination_number_list) && (return false)
  end

  def number_edit
    @page_title = _('Number_edit')
  end

  def number_update
    @page_title = _('Number_edit')
    @number.update_number(params[:number])
    if @number.save
      flash[:status] = _('Number_was_updated')
      redirect_to(action: :destination_number_list)
    else
      flash_errors_for(_('Number_was_not_updated'), @number)
      render(action: :number_edit, id: @number.id)
    end
  end

  def destroy_all_numbers
    BlDstScoring.delete_all
    flash[:status] = _('all_numbers_successfully_deleted')
    redirect_to(action: :destination_number_list) && (return false)
  end

  def number_add
    num = BlDstScoring.new(value: params[:value], score: params[:score])
    num.save ? flash[:status] = _('Number_was_added') :
      flash_errors_for(_('Number_was_not_created'), num)
    redirect_to(action: :destination_number_list) && (return false)
  end

  def import_csv_page_title(step, step_name)
    space = '&nbsp;&nbsp;&nbsp;-&nbsp;&nbsp;&nbsp;'
    @page_title = _('Import_CSV') + space + _('Step') +
                  ': ' + step.to_s + space + step_name
    @page_icon = 'excel.png'
  end

  def destination_prefix_list
    @page_title = _('Destinatio_prefix_scores')
    @page_icon = 'details.png'
    @help_link =
      'http://wiki.kolmisoft.com/index.php/Dynamic_Blacklist_Functionality'

    @options = session[:dst_prefix_list] || {}
    search_params(params)
    numbers = BlDstNewScore.all_numbers(@options)
    page_params(numbers)
    order_by = numbers_order_by(@options)
    @options[:fpage] = @fpage
    @numbers = BlDstNewScore.find_by_search(@options, session[:items_per_page], order_by)
    session[:dst_prefix_list] = @options
  end

  def destroy_all_prefix
    BlDstNewScore.where.not(value: 'default').delete_all
    flash[:status] = _('all_numbers_successfully_deleted')
    redirect_to(action: :destination_prefix_list) && (return false)
  end

  def dst_prefix_destroy
    @prefix.destroy ? flash[:status] = _('number_successfully_deleted') :
      flash_errors_for(_('number_was_not_deleted'), @prefix)
    redirect_to(action: :destination_prefix_list) && (return false)
  end

  def prefix_edit
    @page_title = _('Prefix_edit')
  end

  def prefix_update
    @page_title = _('Prefix_edit')
    @prefix.update_prefix(params[:prefix])
    if @prefix.save
      flash[:status] = _('Prefix_was_updated')
      redirect_to(action: :destination_prefix_list)
    else
      flash_errors_for(_('Prefix_was_not_updated'), @prefix)
      render(action: :prefix_edit, id: @prefix.id)
    end
  end

  def prefix_add
    num = BlDstNewScore.new(value: params[:value], score: params[:score])
    num.save ? flash[:status] = _('Prefix_was_added') :
      flash_errors_for(_('Prefix_was_not_created'), num)
    redirect_to(action: :destination_prefix_list) && (return false)
  end

  def number_import
    @page_title = _('Number_import')
    @page_icon = 'details.png'

    step_names = [
      _('Import_Numbers'),
      _('File_upload'),
      _('Column_assignment'),
      _('Column_confirmation'),
      _('Analysis'),
      _('Import_CDR')
    ]

    @step = params[:step].try(:to_i) || 0
    @step = 0 if @step > step_names.size || @step < 0

    import_csv_page_title(@step, step_names[@step])
    @sep, @dec = Application.nice_action_session_csv(params, session, correct_owner_id)

    catch (:done) do
      step = @step
      import_csv_zero if step == 0
      import_csv_one if step == 1
      import_csv_two if step == 2
      if step > 2
        # check_if_file_in_db
        check_if_filename_in_session
        import_csv_three if step == 3
        if step > 3
          check_existence_of_number_and_score
          import_csv_four('destination') if step == 4
          import_csv_five('destination') if step == 5
        end
      end
    end
  end

  def bad_numbers
    @page_title = _('Bad_rows_from_CSV_file')
    temp_numbers = session[:temp_numbers_import_csv]
     if ActiveRecord::Base.connection.tables.include?(temp_numbers)
       sql = "SELECT * FROM #{temp_numbers}
             WHERE f_error = 1 OR not_found_in_db = 0"
       @rows = ActiveRecord::Base.connection.select_all(sql)
     end
    bad_numbers_session = session[:bad_numbers]
    @options = bad_numbers_session ? bad_numbers_session : {}
    search_params(params)
    page_params(@rows)
    order_by = bad_numbers_order_by(@options)
    @rows = BlDstScoring.find_bad_numbers_by_search(@options, @fpage, session[:items_per_page], order_by, temp_numbers, session[:numbers_import_csv2])
    session[:bad_numbers] = @options
  end

  # ------ Numbers End ------ #

  private

  def bad_numbers_order_by(options)
    table = session[:numbers_import_csv2]
    order_by_option = options[:order_by].to_s.strip
    order_by = if order_by_option == 'value'
                 "col_#{table[:imp_number]}"
               elsif order_by_option == 'score'
                 "col_#{table[:imp_score]}"
               elsif order_by_option == 'nice_error'
                 'nice_error'
               else
                 'id'
               end

    if order_by != ''
      order_by << (options[:order_desc].to_i == 0 ? ' ASC' : ' DESC')
    end

    order_by
  end

  def find_number
    @number = BlDstScoring.where(id: params[:id]).first
    unless @number
      flash[:notice] = _('number_was_not_found')
      redirect_to(action: :destination_number_list) && (return false)
    end
  end

  def find_prefix
    @prefix = BlDstNewScore.where(id: params[:id]).first
    unless @prefix
      flash[:notice] = _('number_was_not_found')
      redirect_to(action: :prefix_scores) && (return false)
    end
  end

  def acc_can_read?
    return if accountant_can_read?('monitorings_manage')
    not_authorized
  end

  def acc_can_write?
    return if accountant_can_write?('monitorings_manage')
    not_authorized
  end
end
