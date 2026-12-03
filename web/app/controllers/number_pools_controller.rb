# -*- encoding : utf-8 -*-
# Number Pools are used for Device or Provider as CallerIDs.
class NumberPoolsController < ApplicationController
  layout 'callc'

  before_action :access_denied, if: -> { !admin? && !reseller? && !accountant? }
  before_action :check_post_method, only:
    [:pool_create, :pool_update, :pool_destroy, :number_create, :number_destroy]

  before_action -> { accountant_access_check(%w[pool_list number_list],'', 'manage_number_pools') }, only: [:pool_list, :number_list]
  before_action -> { accountant_access_check('','%w[pool_new pool_edit pool_destroy number_add number_destroy number_import destroy_all_numbers reset_all_number_counters find_number_pool find_number]', 'manage_number_pools') }, only:
      [:pool_new, :pool_edit, :pool_destroy, :number_add, :number_destroy, :number_import, :destroy_all_numbers, :reset_all_number_counters, :find_number_pool, :find_number]

  before_action :find_number_pool, only:
    [:pool_edit, :pool_update, :pool_destroy, :number_list, :number_import,
     :destroy_all_numbers, :reset_all_number_counters, :bad_numbers, :number_add]
  before_action :find_number, only: [:number_destroy]


  # ------ Number Pools Begin ------ #
  def pool_list
    @page_title = _('Number_Pools')
    @page_icon = 'number_pool.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'

    number_pool_session = session[:number_pool_list]
    @options = number_pool_session ? number_pool_session : {}
    page_params
    order_by = NumberPool.number_pools_order_by(@options)
    # page params
    @total_pools_size = NumberPool.count
    @fpage, @total_pages, @options =
      Application.pages_validator(session, @options, @total_pools_size)
    @page = @options[:page]

    @number_pools = NumberPool.select('number_pools.*, COUNT(n.id) AS num')
                    .joins('LEFT JOIN numbers n ON
                          (n.number_pool_id = number_pools.id)')
                    .where(owner_id: (accountant? ? 0 : current_user.id))
                    .group('number_pools.id')
                    .order(order_by)
                    .limit("#{@fpage}, #{session[:items_per_page].to_i}").all
    session[:number_pool_list] = @options
  end

  def page_params
    page_number_params
    order_params
    order_by_params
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
    (@options[:order_by] = 'id' unless @options[:order_by])
  end

  def pool_new
    @page_title = _('New_number_pool')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'
  end

  def pool_create
    @number_pool = NumberPool.new(params[:number_pool]
                  .merge!(owner_id: (accountant? ? 0 : current_user.id)))
    if @number_pool.save
      flash[:status] = _('number_pool_successfully_created')
      redirect_to(action: :pool_list) && (return false)
    else
      flash_errors_for(_('number_pool_was_not_created'), @number_pool)
      render :pool_new
    end
  end

  def pool_edit
    @page_title = _('number_pool_edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'
  end

  def pool_update
    @number_pool.attributes =
      @number_pool.attributes.merge(params[:number_pool])
    if @number_pool.save
      flash[:status] = _('number_pool_successfully_updated')
      redirect_to(action: :pool_list) && (return false)
    else
      flash_errors_for(_('number_pool_was_not_updated'), @number_pool)
      render :pool_edit
    end
  end

  def pool_destroy
    if @number_pool.destroy
      flash[:status] = _('number_pool_successfully_deleted')
      redirect_to(action: :pool_list) && (return false)
    else
      flash_errors_for(_('number_pool_was_not_deleted'), @number_pool)
      redirect_to(action: :pool_list) && (return false)
    end
  end

  # ------ Number Pools End ------ #

  # ------ Numbers Start ------ #

  def number_list
    @page_title = _('Number_Pools')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'

    number_pool_owner = NumberPool.where(id: params[:id]).first.owner_id
    if number_pool_owner != (accountant? ? 0 : current_user_id)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    number_list_session = session[:number_list]
    @options = number_list_session ? number_list_session : {}

    page_params
    order_by = Number.numbers_order_by(@options)

    number_wcard = params[:s_number] || @options[:s_number]
    number_wcard = '' if params[:clear]
    number_wcard_for_search = number_wcard.gsub('#', '\_') if number_wcard.present?
    @numbers = @number_pool.numbers.retrieve(number_wcard_for_search, order_by)

    # page params
    number_list_page_params
    total_pages = @total_pages.to_i
    @options[:page] = @total_pages if @options[:page].to_i > total_pages && total_pages > 0
    @page = @options[:page]
    @fpage = ((@options[:page] - 1) * @page_size).to_i

    @numbers = @numbers.limit(@page_size).offset(@fpage)

    @options[:s_number] = number_wcard
    session[:number_list] = @options
  end

  def number_list_page_params
    @page_size = session[:items_per_page].to_i
    @total_numbers_size = @numbers.size
    @total_pages = (@total_numbers_size / @page_size.to_f).ceil
    @options[:page] = @options[:page].to_i < 1 ? 1 : @options[:page].to_i
  end

  def number_destroy
    @number.destroy ? flash[:status] = _('number_successfully_deleted') :
      flash_errors_for(_('number_was_not_deleted'), @number_pool)
    redirect_to(action: :number_list, id: @number.number_pool_id) &&
      (return false)
  end

  def destroy_all_numbers
    @number_pool.numbers.where("").delete_all
    flash[:status] = _('all_numbers_successfully_deleted')
    redirect_to(action: :number_list, id: @number_pool.id) && (return false)
  end

  def reset_all_number_counters
    ActiveRecord::Base.connection.execute("UPDATE numbers SET counter = 0 WHERE number_pool_id = #{@number_pool.id};")
    flash[:status] = _('All_Number_Counters_successfully_reset')
    redirect_to(action: :number_list, id: @number_pool.id) && (return false)
  end

  def number_add
    number = params[:number]
    if Number.where(number: number.strip.chomp.gsub('#', '_'), number_pool_id: params[:id]).first.blank?
      number_to_add = Number.new(number: number.strip.chomp.gsub('#', '_'), number_pool_id: params[:id])
    end

    if number_to_add.blank?
      flash[:notice] = _('Number_already_exist')
    elsif number_to_add.errors.empty? && number_to_add.save
      flash[:status] = _('Number_added')
    else
      flash_errors_for(_('Bad_number'), number_to_add)
    end
    redirect_to(action: :number_list, id: @number_pool.id) && (return false)
  end

  def number_import
    @page_title = _('Number_import')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'

    @step = 1
    @step = params[:step].to_i if params[:step]
    number_pool_id = @number_pool.id

    if @step == 2
      if params[:file]
        @file = params[:file]
        if @file.size > 0

          if !@file.respond_to?(:original_filename) || !@file.respond_to?(:read) || !@file.respond_to?(:rewind)
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'number_import', id: @campaign.id, step: '0') &&
              (return false)
          end

          @imported_numbers = 0
          numbers_to_import = 0
          @bad_numbers_quantity = 0
          array_for_sql = []
          bad_numbers = []

          begin
            @file.rewind
            file = @file.read
            session[:file_size] = file.size

            # Creating temp table.
            ActiveRecord::Base.connection.execute("DROP TABLE IF EXISTS temp_numbers_#{number_pool_id}")
            ActiveRecord::Base.connection.execute("CREATE TEMPORARY TABLE temp_numbers_#{number_pool_id} (number VARCHAR(255), number_pool_id int(11))")
            file.each_line { |file_line|
              test_line = file_line.to_s.strip.chomp
              if file_line.to_s.strip.force_encoding('UTF-8').valid_encoding? && file_line.present?
                numbers_to_import += 1
                array_for_sql << "('#{file_line.strip.chomp.gsub('#', '_')}', #{number_pool_id})"
              end
            }

            @total_numbers = numbers_to_import + @bad_numbers_quantity

            `chmod 777 /tmp/bad_numbers.txt`

            File.open('/tmp/bad_numbers.txt', 'w+') do |line|
              line.write(bad_numbers.join("\n"))
            end

            # Remove working files on DB servers
            Server.where(db: 1).each do |server|
              server.execute_command_in_server(
                "rm -rf /tmp/mor/existing_numbers_in_db_#{number_pool_id}.txt "\
                "/tmp/mor/duplicate_numbers_in_file_#{number_pool_id}.txt"
              )
            end

            # For the case when local server is not in the servers list
            system("rm -rf /tmp/mor/existing_numbers_in_db_#{number_pool_id}.txt "\
                   "/tmp/mor/duplicate_numbers_in_file_#{number_pool_id}.txt")

            # Inserting numbers into temp table.
            sql = "INSERT INTO temp_numbers_#{number_pool_id} (number, number_pool_id) VALUES #{array_for_sql.join(", ")}"
            ActiveRecord::Base.connection.execute(sql) if numbers_to_import > 0

            # Existing numbers in db.
            existing_numbers_query = "SELECT temp_numbers_#{number_pool_id}.number
                                      INTO OUTFILE '/tmp/mor/existing_numbers_in_db_#{number_pool_id}.txt'
                                      FIELDS TERMINATED BY ','
                                      LINES TERMINATED BY '\n'
                                      FROM temp_numbers_#{number_pool_id}
                                      LEFT JOIN numbers ON (numbers.number = temp_numbers_#{number_pool_id}.number AND numbers.number_pool_id = #{number_pool_id})
                                      WHERE numbers.number IS NOT NULL"
            ActiveRecord::Base.connection.execute(existing_numbers_query)

            # Duplicate numbers with their count.
            duplicate_numbers_in_file = "SELECT number
                                          INTO OUTFILE '/tmp/mor/duplicate_numbers_in_file_#{number_pool_id}.txt'
                                          FIELDS TERMINATED BY ','
                                          LINES TERMINATED BY '\n'
                                          FROM temp_numbers_#{number_pool_id}
                                          GROUP BY number HAVING COUNT(number) > 1"
            ActiveRecord::Base.connection.execute(duplicate_numbers_in_file)

            # Successfully imported numbers.
            imported_numbers_count_query = "SELECT COUNT(DISTINCT temp_numbers_#{number_pool_id}.number) AS imported_numbers
                                            FROM temp_numbers_#{number_pool_id}
                                            LEFT JOIN numbers ON (numbers.number = temp_numbers_#{number_pool_id}.number AND numbers.number_pool_id = #{number_pool_id})
                                            WHERE numbers.number IS NULL"

            @imported_numbers = ActiveRecord::Base.connection.select_value(imported_numbers_count_query)

            # Inserting unique numbers into numbers table.
            inserting_query = "INSERT INTO numbers(number, number_pool_id)
                                                  (SELECT DISTINCT temp_numbers_#{number_pool_id}.number,
                                                                   temp_numbers_#{number_pool_id}.number_pool_id
                                                   FROM temp_numbers_#{number_pool_id}
                                                   LEFT JOIN numbers ON (numbers.number = temp_numbers_#{number_pool_id}.number AND numbers.number_pool_id = #{number_pool_id})
                                                   WHERE numbers.number IS NULL)"
            ActiveRecord::Base.connection.execute(inserting_query)


            if @total_numbers == @imported_numbers
              flash[:status] = _('Numbers_successfully_imported')
            else
              flash[:status] = _('M_out_of_n_numbers_imported', @imported_numbers, @total_numbers)
              @bad_numbers_quantity = @total_numbers - @imported_numbers
            end
          rescue StandardError
            flash[:notice] = _('Number_import_error')
            redirect_to(action: :number_import, id: number_pool_id) && (return false)
          end
        else
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'number_import', id: number_pool_id) &&
            (return false)
        end
      else
        flash[:notice] = _('Please_upload_file')
        redirect_to(action: 'number_import', id: number_pool_id) &&
          (return false)
      end
    end
  end

  def bad_numbers
    @page_title = _('Bad_numbers_from_file')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Number_Pool'

    @rows = []
    File.open("/tmp/bad_numbers.txt", "r").each_line { |bad_number| @rows << bad_number }

    @dup_numbers = @number_pool.bad_numbers
  end

  # ------ Numbers End ------ #

  private

  def find_number_pool
    @number_pool = NumberPool.where(id: params[:id]).first
    unless @number_pool
      flash[:notice] = _('number_pool_was_not_found')
      redirect_to(action: :pool_list) && (return false)
    end
  end

  def find_number
    @number = Number.where(id: params[:id]).first
    unless @number
      flash[:notice] = _('number_was_not_found')
      redirect_to(action: :number_list) && (return false)
    end
  end
end
