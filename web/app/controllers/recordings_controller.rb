# -*- encoding : utf-8 -*-
# Recorded Users' calls, for Monitoring purposes.
class RecordingsController < ApplicationController
  layout 'callc'

  before_action :check_localization
  before_action :addon_on?
  before_action :authorize, if: -> { !accountant? }
  before_action :check_post_method, only:
    [:destroy_recording, :destroy, :update, :list_users_update]
  before_action :res_authorization, only: [:show]
  before_action :res_recordings_auth, only:
    [:recordings, :bulk_management, :bulk_delete, :recordings_checkboxes]
  before_action :find_user, only: [:recordings]
  before_action :new_quality_test, only: [:quality_test, :quality_test_add]
  before_action :bulk_management_authorization, only: %i(bulk_management)
  before_action :bulk_management_get_device, only: %i(bulk_management)
  before_action :find_user_params_user_id, only: [:make_all_own_recordings_visible, :make_all_own_recordings_invisible]

  before_action { |method|
    view = [:play_rec, :play_recording, :show, :get_recording, :quality_test, :bulk_management, :bulk_delete]
    edit = [
        :edit, :update, :setup, :destroy, :destroy_recording, :quality_test_add, :quality_test_destroy,
        :list_users_update, :update_recording, :bulk_management, :bulk_delete,
        :make_all_own_recordings_visible, :make_all_own_recordings_invisible
    ]
    allow_read, allow_edit = method.check_read_write_permission(
        view, edit, { role: 'accountant', right: :acc_recordings_manage, ignore: true }
    )
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  }

  def get_recording
    rec_id = params[:rec]
    rec = Recording.where(id: rec_id).first
    rec_dst_user_id = rec.dst_user_id
    rec_users = User.where(id: [rec.try(:user_id), rec_dst_user_id]) if rec
    is_authorized = (rec_users.map(&:owner_id) + [rec.user_id, rec_dst_user_id, 0]).include? correct_owner_id if rec
    rec_mp3_file = "/home/mor/public/recordings/#{rec.mp3}"

    if rec_id.blank? || rec_users.blank?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    elsif !is_authorized
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      redirect_to(:root) && (return false)
    else
      rec_mp3 = File.read(rec_mp3_file) rescue nil
      unless rec && rec_mp3
        flash[:notice] = _('Recording_was_not_found')
        redirect_to(:root) && (return false)
      else
        send_data(File.open(rec_mp3_file).read, filename: rec.nice_file_name)
      end
    end
  end

  def play_rec
    @page_title = ''
    @rec = Recording.where(id: params[:rec]).first
    unless @rec
      flash[:notice] = _('Recording_was_not_found')
      redirect_to(:root) && (return false)
    end
    @rec_folder = defined?(Recordings_Folder) ? Recordings_Folder : '/var/spool/asterisk/monitor/'
    @title = Confline.get_value('Admin_Browser_Title')
    render(layout: 'play_rec')
  end

  # Plays recording in new popup window.
  def play_recording
    @page_title = ''
    @rec = Recording.where(id: params[:id]).first
    unless @rec
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end

    @recording = ''
    if @rec
      server_path = get_server_path(@rec.local)
      user_rec = check_user_for_recording(@rec)
      return false unless user_rec

      @title = Confline.get_value('Admin_Browser_Title')

      @recording = server_path.to_s + @rec.mp3
      @rec.play
    end
    render(layout: 'play_rec')
  end

  # Lists recordings for user.
  def list_recordings
    @page_title = _('Recordings')
    @page_icon = 'music.png'

    unless current_user.recording_enabled.to_i == 1 && show_recordings? && user? && !!session[:simple_user_menu_permissions][:recordings]
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @user = User.where(id: session[:user_id]).first

    @server_path = get_server_path(1)
    @remote_server_path = get_server_path(0)

    change_date

    default_options = {
      page: 1,
      order_desc: 1,
      order_by: 'datetime',
      s_destination: '',
      s_source: '',
      search_on: 0,
      s_device: 'all'
    }

    @options = session[:user_recording_options] || {}

    if params[:clear].to_i == 1
      @options = default_options
      @search = 0
      change_date_to_present
    else
      set_options_from_params(@options, params, default_options)
    end

    @search = (params[:search_on] || @options[:search_on]).to_i
    @search_source = (params[:s_source] || @options[:s_source]).to_s
    @search_destination = (params[:s_destination] || @options[:s_destination]).to_s
    @date_from = params[:date_from_link] || limit_search_by_days
    @date_till = params[:date_till_link] || session_till_datetime
    @device = (params[:s_device] || @options[:s_device]).to_i

    conditions_str = "recordings.datetime BETWEEN #{ActiveRecord::Base::sanitize(@date_from)} AND #{ActiveRecord::Base::sanitize(@date_till)} AND deleted = 0"

    if @search_source.present?
      conditions_str << " AND calls.src LIKE #{ActiveRecord::Base::sanitize(@search_source)}"
    end

    if @search_destination.present?
      conditions_str << " AND calls.dst LIKE #{ActiveRecord::Base::sanitize(@search_destination)}"
    end
    if @device > 0
      conditions_str << " AND (recordings.src_device_id = #{@device} OR recordings.dst_device_id = #{@device})"
    end

    user_id = @user.id
    conditions_str << " AND ((recordings.user_id = #{user_id} AND visible_to_user = 1) OR
                             (recordings.dst_user_id = #{user_id} AND visible_to_dst_user = 1))"

    @size = Recording.select('DISTINCT recordings.id')
            .joins('LEFT JOIN devices as src
              ON (src.id = recordings.src_device_id)')
            .joins('LEFT JOIN devices as dst
              ON (dst.id = recordings.dst_device_id)')
            .joins('LEFT JOIN users src_user
              ON (src_user.id = src.user_id)')
            .joins('LEFT JOIN users dst_user
              ON (dst_user.id = dst.user_id)')
            .joins('LEFT JOIN calls
              ON (calls.uniqueid = recordings.uniqueid
              AND calls.calldate = recordings.datetime)')
            .where(conditions_str).count

    fpage, @total_pages, @options = Application.pages_validator(session, @options, @size)

    sql = "SELECT * FROM (SELECT recordings.*, calls.real_billsec, calls.disposition, calls.dst AS call_dst,
              calls.id AS real_call_id, calls.src AS call_src, src.extension AS src_extension,
              src.username AS src_username, dst.extension AS dst_extension, dst.username AS dst_username,
              dst.user_id AS dst_userid, src.user_id AS src_userid
           FROM recordings
           LEFT JOIN devices as src ON (src.id = recordings.src_device_id)
           LEFT JOIN devices as dst ON (dst.id = recordings.dst_device_id)
           LEFT JOIN users src_user ON (src_user.id = src.user_id)
           LEFT JOIN users dst_user ON (dst_user.id = dst.user_id)
           LEFT JOIN calls ON (calls.uniqueid = recordings.uniqueid AND calls.calldate = recordings.datetime)
           WHERE #{conditions_str}
           ORDER BY calls.uniqueid, real_call_id DESC) AS A
           GROUP BY A.id
           ORDER BY A.datetime DESC LIMIT #{fpage}, #{session[:items_per_page]}"

    @recordings = Recording.find_by_sql(sql)
    @devices = Device.select('devices.*')
                       .joins('LEFT JOIN users ON (users.id = devices.user_id)')
                       .where(["device_type != 'FAX' AND user_id = ? AND hide_from_user = 0 AND name NOT LIKE 'mor_server_%'", current_user])
    @show_recordings_with_zero_billsec = (Confline.get_value('Show_recordings_with_zero_billsec').to_i == 1)
    session[:user_recording_options] = @options
  end

  # Recording edit action for admin and reseller.

  def edit
    @page_title = _('Edit_Recording')
    @page_icon = 'edit.png'
    @recording = Recording.where(id: params[:id]).first
    unless @recording
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end
    access = check_user_for_recording(@recording)
    return false unless access
  end

  # Recording edit action for user.

  def edit_recording
    @page_title = _('Edit_Recording')
    @page_icon = 'edit.png'
    @recording = Recording.where(id: params[:id]).first
    unless @recording
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end
    user_rec = check_user_for_recording(@recording)
    return false unless user_rec
  end

 # Recording update action for admin and reseller.

  def update
    @recording = Recording.where(id: params[:id]).first
    unless @recording
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end
    good_for_recording = check_user_for_recording(@recording)
    return false unless good_for_recording

    @recording.comment = params[:recording][:comment].to_s
    if @recording.save
      flash[:notice] = _('Recording_was_updated')
    else
      flash[:notice] = _('Recording_was_not_updated')
    end
    redirect_to(action: 'list_recordings') and return false
  end

  # Recording update action for user

  def update_recording
    @recording = Recording.where(id: params[:id]).first
    unless @recording
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end
    access = check_user_for_recording(@recording)
    return false unless access

    param_recordings = params[:recording]

    if session[:usertype] == 'user'
      @recording.user_comment = param_recordings[:user_comment].to_s
      action = 'list_recordings'
    else
      @recording.comment = param_recordings[:comment].to_s
      action = 'recordings'
    end

    if @recording.save
      flash[:status] = _('Recording_was_updated')
    else
      flash[:notice] = _('Recording_was_not_updated')
    end
    redirect_to(action: action) && (return false)
  end

  def list_users
    @page_title = _('Users')
    @page_icon = 'vcard.png'
    @roles = Role.where("name !='guest'").all
    @items_per_page = Confline.get_value('Items_Per_Page').to_i

    @search = params[:search_on].try(:to_i) || 0
    @page = params[:page].try(:to_i) || 1
    @search_username = params[:s_username] || ''
    @search_fname = params[:s_first_name] || ''
    @search_lname = params[:s_last_name] || ''
    @search_agrnumber = params[:s_agr_number] || ''
    @search_sub = params[:sub_s].try(:to_i) || -1
    @search_type = params[:user_type] || -1
    @search_account_number = params[:s_acc_number] || ''
    @search_clientid = params[:s_clientid] || ''

    @users, @size = User.list_for_recordings(params, session)

    @total_pages = (@size / @items_per_page.to_d).ceil
    @page_select_params = {
      s_username: @search_username,
      s_first_name: @search_fname,
      s_last_name: @search_lname,
      s_agr_number: @search_agrnumber,
      sub_s: @search_sub,
      user_type: @search_type,
      s_acc_number: @search_account_number,
      s_clientid: @search_clientid
    }
  end

  def recordings
    @page_title = _('Recordings')
    @page_icon = 'music.png'
    change_date
    owner_id = correct_owner_id

    unless show_rec?
      flash[:notice] = partner? ? _('Dont_be_so_smart') : _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end

    unless recordings_addon_active?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    default_options = {
      page: 1,
      order_desc: 1,
      order_by: 'datetime',
      s_destination: '',
      s_source: '',
      s_user: '',
      s_user_id: -2,
      s_device: 'all'
    }

    @options = session[:recording_options] || {}

    if params[:clear].to_i == 1
      @options = default_options
      @search = 0
      change_date_to_present
    else
      set_options_from_params(@options, params, default_options)
    end

    if params[:search_on]
      @search = 1
    end

    @devices = []
    param_s_user_id = params[:s_user_id]
    @user = (param_s_user_id || @options[:s_user_id]).to_i
    @device = (params[:s_device] || @options[:s_device]).to_i
    @search_source = (params[:s_source] || @options[:s_source]).to_s
    @search_destination = (params[:s_destination] || @options[:s_destination]).to_s
    @date_from = params[:date_from_link] || limit_search_by_days
    @date_till = params[:date_till_link] || session_till_datetime

    if @user_passed.present? && param_s_user_id.blank?
      @user = @user_passed.try(:id).to_i
      @options[:s_user] = nice_user(@user_passed)
    end

    @options[:s_user_id] = @user
    @options[:s_device] = @device
    @options[:s_source] = @search_source
    @options[:s_destination] = @search_destination

    # Check if user belongs to owner
    users_exist = @user > 0
    if users_exist
      user = User.where(id: @user).first
      if user.try(:owner_id) != owner_id
        dont_be_so_smart
        redirect_to :root
        return false
      end
    else
      @options[:s_user] = ''
      @options[:s_user_id] = '-2'
    end

    conditions_str = "(src_user.owner_id = #{owner_id} OR dst_user.owner_id = #{owner_id}) AND
                      (recordings.datetime BETWEEN '#{@date_from}' AND '#{@date_till}')"

    if users_exist
      conditions_str << " AND (recordings.user_id = #{@user} OR recordings.dst_user_id = #{@user})"
      @devices = Device.select('devices.*')
                       .joins('LEFT JOIN users ON (users.id = devices.user_id)')
                       .where(["users.owner_id = ? AND device_type != 'FAX' AND user_id = ? AND hide_from_user = 0 AND name NOT LIKE 'mor_server_%'", owner_id, @user])
    end

    if @device > 0
      conditions_str << " AND (recordings.src_device_id = #{@device} OR recordings.dst_device_id = #{@device})"
    end

    if @search_source.present?
      conditions_str << " AND calls.src LIKE '#{@search_source}'"
    end

    if @search_destination.present?
      conditions_str << " AND calls.dst LIKE '#{@search_destination}'"
    end

    if current_user.show_only_assigned_users.to_i == 1
      conditions_str << " AND (src_user.responsible_accountant_id = #{current_user_id} OR dst_user.responsible_accountant_id = #{current_user_id})"
    end


    @size = Recording.select('DISTINCT recordings.id')
            .joins('LEFT JOIN devices as src
              ON (src.id = recordings.src_device_id)')
            .joins('LEFT JOIN devices as dst
              ON (dst.id = recordings.dst_device_id)')
            .joins('LEFT JOIN users src_user
              ON (src_user.id = src.user_id)')
            .joins('LEFT JOIN users dst_user
              ON (dst_user.id = dst.user_id)')
            .joins('LEFT JOIN calls
              ON (calls.uniqueid = recordings.uniqueid
              AND calls.calldate = recordings.datetime)')
            .where(conditions_str).count

    fpage, @total_pages, @options = Application.pages_validator(session, @options, @size)
    order_asc = @options[:order_desc].to_i == 0 ? 'ASC' : 'DESC'
    options_order_by = @options[:order_by]
    order_by = %w(src dst).include?(options_order_by.to_s) ? "call_#{options_order_by}" : options_order_by

    sql = "SELECT * FROM (SELECT recordings.*, calls.real_billsec, calls.disposition, calls.dst AS call_dst,
              calls.id AS real_call_id, calls.src AS call_src, src.extension AS src_extension, src.username AS src_username,
              dst.extension AS dst_extension, dst.username AS dst_username,
               dst.user_id AS dst_userid, src.user_id AS src_userid
           FROM recordings
           LEFT JOIN devices as src ON (src.id = recordings.src_device_id)
           LEFT JOIN devices as dst ON (dst.id = recordings.dst_device_id)
           LEFT JOIN users src_user ON (src_user.id = src.user_id)
           LEFT JOIN users dst_user ON (dst_user.id = dst.user_id)
           LEFT JOIN calls ON (calls.uniqueid = recordings.uniqueid AND calls.calldate = recordings.datetime)
           WHERE #{conditions_str}
           ORDER BY calls.uniqueid, real_call_id DESC) AS A
           GROUP BY A.id
           ORDER BY #{order_by} #{order_asc} LIMIT #{fpage}, #{session[:items_per_page]}"

    @recordings = Recording.find_by_sql(sql)
    @server_path = get_server_path(1)
    @remote_server_path = get_server_path(0)
    @show_recordings_with_zero_billsec = (Confline.get_value('Show_recordings_with_zero_billsec').to_i == 1)
    session[:recording_options] = @options
  end

  def list_users_update
    @search = (params[:search_on] || 0).to_i
    @page = (params[:fs_page] || 1).to_i
    @search_username = params[:fs_username] || ''
    @search_fname = params[:fs_first_name] || ''
    @search_lname = params[:fs_last_name] || ''
    @search_agrnumber = params[:fs_agr_number] || ''
    @search_sub = params[:fsub_s] || -1
    @search_type = params[:fuser_type] || -1
    @search_account_number = params[:fs_acc_number] || ''
    @search_clientid = params[:fs_clientid] || ''
    users = {}
    params.each do |key, value|
      if key.scan(/recording_enabled_|recording_forced_enabled_|recording_hdd_quota_|recordings_email_|recordings_delete_older_than_/).size > 0
        num = key.gsub(/recording_enabled_|recording_forced_enabled_|recording_hdd_quota_|recordings_email_|recordings_delete_older_than_/, '')
        unless users[num]
          users[num] = User.where(id: num).first
        end
      end
    end
    users.each do |num, user|
      user_recording_enable = user.recording_enabled
      recording_before = "#{user_recording_enable}#{user.recording_forced_enabled}"
      user.update_recordings_permissions(params, num)
      recording_after = "#{user_recording_enable}#{user.recording_forced_enabled}"
      if recording_before != recording_after
        user.devices.where(device_type: %w(sip iax2 h323 dahdi virtual)).each { |device| configure_extensions(device.id, {api: 1}) }
      end
    end
    flash[:status] = _('Users_have_been_updated')
    redirect_to action: 'list_users', page: @page, s_username: @search_username, s_first_name: @search_fname, s_last_name: @search_lname, s_agr_number: @search_agrnumber, sub_s: @search_sub, user_type: @search_type, s_acc_number: @search_account_number, s_clientid: @search_clientid and return false
  end

  def make_all_own_recordings_visible
    @user.make_all_own_recordings_visible

    flash[:status] = _('All_own_Recordings_for_User_was_successfully_made_visible')
    redirect_to(action: :list_users)
  end

  def make_all_own_recordings_invisible
    @user.make_all_own_recordings_invisible

    flash[:status] = _('All_own_Recordings_for_User_was_successfully_made_invisible')
    redirect_to(action: :list_users)
  end

  def destroy_recording
    @recording = Recording.where(id: params[:id]).first

    unless @recording
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end

    user_rec = check_user_for_recording(@recording)
    return false unless user_rec

    if @recording.destroy_all_data
      flash[:status] = _('Recording_was_destroyed')
    else
      flash[:notice] = _('Recording_was_not_destroyed')
    end
    redirect_to(:back) && (return false)
  end

  def destroy
    rec = Recording.where(id: params[:id]).first

    unless rec
      flash[:notice] = _('Recording_was_not_found')
      (redirect_to :root) && (return false)
    end

    user_rec = check_user_for_recording(rec)
    return false unless user_rec

    notice = rec.destroy_rec(session)
    if !notice
      (redirect_to :root) && (return false)
    else
      flash[:status] = notice
    end

    redirect_to action: :list_recordings
  end

  def bulk_management
    @page_title = _('Bulk_management')
    @page_icon = 'music.png'
    @find_rec_size = -1
    @param_rec_action = get_bulk_action
    session[:recordings_delete_cond] = nil
    if @param_rec_action != 0
      @type = @param_rec_action
      if @param_rec_action == 1 || @param_rec_action == 3
        bulk_by_devices_and_date
      elsif @param_rec_action == 2
        bulk_by_date
      end
      check_recordings_size
    end
  end

  def bulk_delete
    recordings_delete_cond = session[:recordings_delete_cond]

    if session[:delete_by_date]
      recordings = Recording.
          joins('LEFT JOIN devices as src ON (src.id = recordings.src_device_id)').
          joins('LEFT JOIN devices as dst ON (dst.id = recordings.dst_device_id)').
          joins('LEFT JOIN users src_user ON (src_user.id = src.user_id)').
          joins('LEFT JOIN users dst_user ON (dst_user.id = dst.user_id)').
          where(recordings_delete_cond).
          readonly(false).all
    else
      recordings = Recording.
          joins('JOIN users ON users.id = recordings.user_id').
          where(recordings_delete_cond).
          readonly(false).all
    end

    recordings.each do |rec|
      unless rec
        flash[:notice] = _('Recording_was_not_found')
        (redirect_to :root) && (return false)
      end

      return false unless check_user_for_recording(rec)

      if rec.destroy_all_data
        flash[:status] = _('Recordings_was_destroyed')
      else
        flash[:notice] = _('Recordings_was_not_destroyed')
        redirect_to(action: :recordings) && (return false)
      end
    end

    redirect_to(action: (user? ? :list_recordings : :recordings)) && (return false)
  end

  def recordings_checkboxes
    param_recording_ids = params[:recording_ids]
    if param_recording_ids.present?
      recordings = recordings_correct_owner(param_recording_ids)

      case params[:commit].to_s
        when _('Delete_Selected')
          delete_selected_recordings(recordings)
          flash_status = _('Selected_Recordings_were_deleted')
        when _('Download_Selected')
          download_selected_recordings(recordings) && (return false)
      end

      flash[:status] = flash_status if flash_status
    else
      flash[:notice] = _('No_Recordings_were_selected')
    end
    action = user? ? :list_recordings : :recordings
    redirect_to(action: action) && (return false)
  end

  def quality_test
    @page_title = _('Quality_Test')
    @page_icon = 'phone_sound.png'

    @recordings_quality_tests = RecordingsQualityTest.all
  end

  def quality_test_add
    @recordings_quality_test.active = 1
    @recordings_quality_test.created_at = Time.now
    if @recordings_quality_test.save
      flash[:status] = _('Quality_Test_successfully_created')
      redirect_to(action: :quality_test)
    else
      flash_errors_for(_('Quality_Test_was_not_created'), @recordings_quality_test)
      redirect_to(action: :quality_test, recordings_quality_test: params[:recordings_quality_test])
    end
  end

  def quality_test_destroy
    @recordings_quality_test = RecordingsQualityTest.where(id: params[:id]).first
    if @recordings_quality_test.blank?
      flash[:notice] = _('Quality_Test_was_not_found')
    else
      @recordings_quality_test.destroy
      flash[:status] = _('Quality_Test_successfully_deleted')
    end
    redirect_to(action: :quality_test) && (return false)
  end

  def check_play_download
    return unless request.xhr?
    # no recordings on the page: answer with an empty list (old MOR sent nothing and the page script failed)
    return render(json: {data: []}) if params[:id].blank?
    responses = Recording.check_recording_presence(params[:id])
    render json: {data: responses}
  end

  private

  def new_quality_test
    options = {recordings_quality_test: {}}
    [:email, :destination_group_id, :calls_quantity].each do |key|
      options[:recordings_quality_test][key] = params[:recordings_quality_test][key].to_s.strip
    end
    @recordings_quality_test = RecordingsQualityTest.new(options[:recordings_quality_test])
  end

  def recordings_correct_owner(recording_ids = [])
    recording_ids.map! { |id| Recording.where(id: id).first }.delete_if { |rec| !check_user_for_recording(rec, false) }
  end

  def delete_selected_recordings(recordings = [])
    recordings.each { |recording| recording.destroy_all_data }
  end

  def download_selected_recordings(recordings = [])
    recordings.delete_if { |rec| !rec.check_if_file_exist }
    rec_size = recordings.size

    if rec_size == 1
      recording = recordings.first

      send_data(
          File.open("/home/mor/public/recordings/#{recording.mp3}").read,
          filename: recording.nice_file_name
      ) rescue nil
    elsif rec_size > 1
      tar_foldername = "recordings_#{Time.now.to_i}"
      tar_filepath = "/tmp/mor/recordings/#{tar_foldername}"
      `mkdir -p #{tar_filepath}`

      # Rename Recordings and temporary store them into /tmp/mor/recordings/
      recordings.each do |record|
        `cp /home/mor/public/recordings/#{record.uniqueid}.mp3 #{tar_filepath}/#{record.nice_file_name}`
      end

      # Create tar.gz and send it
      `tar -czf #{tar_filepath}.tar.gz --directory=/tmp/mor/recordings/ #{tar_foldername}`
      send_data(File.open("#{tar_filepath}.tar.gz").read, filename: "#{tar_foldername}.tar.gz") rescue nil

      # Cleanup
      `rm -rf #{tar_filepath}/`
      `rm -rf #{tar_filepath}.tar.gz`
    end
  end

  def check_user_for_recording(recording, redirect = true)
    if recording.blank?
      if redirect
        dont_be_so_smart
        redirect_to :root
      end
      return false
    end

    session_user_id = session[:user_id]
    rec_user_id = recording.user_id
    user_id = rec_user_id if rec_user_id.present?
    rec_user_not_equal = user_id != session_user_id
    if ((rec_user_not_equal &&
      recording.dst_user_id != session_user_id)) && user?
      if redirect
        dont_be_so_smart
        redirect_to :root
      end
      return false
    end
    if session[:usertype] == 'reseller' &&
       ((recording.user.try(:owner_id) != session_user_id) &&
        (recording.dst_user.try(:owner_id) != session_user_id))
      if rec_user_not_equal && (user_id != -1)
        if redirect
          dont_be_so_smart
          redirect_to :root
        end
        return false
      end
    end
    true
  end

  def addon_on?
    unless rec_active?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  def res_authorization
    if reseller?
      device = Device.where(id: params[:show_rec]).first
      user = device.user if device
      if user && (user.owner_id != current_user.id)
        flash[:notice] = _('You_have_no_view_permission')
        (redirect_to :root) && (return false)
      end
    end
  end

  def res_recordings_auth
    if reseller? && User.current.recording_enabled.to_i != 1
      flash[:notice] = _('You_have_no_view_permission')
      (redirect_to :root) && (return false)
    end
  end

  def set_order_by
    param_order_by = params[:order_by]
    param_order_desc = params[:order_desc]
    @options = session[:recordings_ordering] || { order_by: 'datetime', order_desc: 1 }
    @options[:order_by] = param_order_by if param_order_by.present?
    @options[:order_desc] = param_order_desc if param_order_desc.present?
    session[:recordings_ordering] = @options
    @options[:order_by] = 'recordings.datetime' unless Recording.new.respond_to?(@options[:order_by]) ||
                                                                             Call.new.respond_to?(@options[:order_by])
    order_by_calls = %w(src dst).include?(@options[:order_by].to_s) ? 'call_' : ''
    @options[:order_full] = "#{order_by_calls}#{@options[:order_by]} #{@options[:order_desc].to_i == 1 ? ' DESC' : ' ASC'}"
  end

  def set_variables_by_params
    @page = (params[:page] || 1).to_i
    @search = (params[:search_on] || 0).to_i
    @search_source = params[:s_source] || ''
    @search_destination = params[:s_destination] || ''
    @date_from = params[:date_from_link] || limit_search_by_days
    @date_till = params[:date_till_link] || session_till_datetime
  end

  def find_user
    search_id = params[:id]
    if search_id.present?
      unless @user_passed = User.where(id: search_id.to_i,
                        owner_id: current_user.get_corrected_owner_id).first
        flash[:notice] = _('User_was_not_found')
        redirect_to(:root) && (return false)
      end
    end
  end

  def get_bulk_action
    if params[:rec_device].to_i == 1 && params[:rec_date].to_i == 1
      3
    elsif params[:rec_device].to_i == 1
      1
    elsif params[:rec_date].to_i == 1
      2
    else
      0
    end
  end

  def bulk_management_authorization
    unless !user? || (current_user.recording_enabled.to_i == 1 && show_recordings? && user? && !!session[:simple_user_menu_permissions][:recordings])
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    unless show_rec?
      flash[:notice] = partner? ? _('Dont_be_so_smart') : _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end
  end

  def bulk_management_get_device
    if (params[:recordings_action_device].to_i != 0 || params[:recordings_action_date].to_i != 0) && !user?
      @devices = Device.where("user_id = #{params[:s_user_id]} AND device_type != 'FAX'")
    elsif user?
      @devices = Device.where("user_id = #{current_user_id} AND device_type != 'FAX'")
    else
      @devices = []
    end
  end

  def bulk_by_devices_and_date
    cond = 'id = -1'
    s_device = params[:s_device]
    current_user_id = current_user.id
    if s_device.to_s == 'all'
      @device = _('All')
      devices = Device.where("device_type != 'FAX' AND user_id = #{user? ? current_user_id : params[:s_user_id]}")
      if devices.blank?
        flash[:notice] = (user? ? _('You_do_not_have_any_Devices') : _('User_does_not_have_any_Devices'))
        redirect_to(action: :bulk_management, s_user: params[:s_user], s_user_id: params[:s_user_id],
          recordings_action_device: params[:rec_device],
          recordings_action_date: params[:rec_date],
          s_device: params[:s_device]) && (return false)
      end

      devices_id = devices.pluck(:id).join(', ')
      cond = if user?
               "(recordings.src_device_id IN (#{devices_id}) OR recordings.dst_device_id IN (#{devices_id}))
                AND ((recordings.user_id = #{current_user_id} AND visible_to_user = 1)
                OR (recordings.dst_user_id = #{current_user_id} AND visible_to_dst_user = 1))"
             else
               "(recordings.src_device_id IN (#{devices_id}))"
             end
    else
      @device = Device.where(id: s_device).first
      unless @device
        flash[:notice] = _('Device_was_not_found')
        redirect_back_or_default('/callc/main')
      end

      if @device.user.owner_id == current_user_id || @device.user.id == current_user_id
        cond = if user?
                 "(recordings.src_device_id = #{q(@device.id)} OR recordings.dst_device_id = #{q(@device.id)})
                  AND ((recordings.user_id = #{current_user_id} AND visible_to_user = 1)
                        OR (recordings.dst_user_id = #{current_user_id} AND visible_to_dst_user = 1))"
               else
                 "(recordings.src_device_id = #{q(@device.id)})"
               end
      else
        dont_be_so_smart
        redirect_to(:root) && (return false)
      end
    end

    if @param_rec_action == 3
      change_date
      cond += "AND (datetime BETWEEN '#{limit_search_by_days}' AND '#{session_till_datetime}')"
    else
      cond += "AND (datetime BETWEEN '#{limit_search_by_days}' AND '#{Time.now}')" if limit_search_by_days_from_now.present?
    end
    @find_rec_size = Recording.where(cond).size

    session[:delete_by_date] = false
    session[:recordings_delete_cond] = cond
  end

  def bulk_by_date
    cond = 'id = -1'
    current_user_id = current_user.id
    change_date

    cond = if user?
             "datetime BETWEEN '#{limit_search_by_days}' AND '#{session_till_datetime}'
              AND ((recordings.user_id = #{current_user_id} AND visible_to_user = 1)
                    OR (recordings.dst_user_id = #{current_user_id} AND visible_to_dst_user = 1))"
          else
            "datetime BETWEEN '#{limit_search_by_days}' AND '#{session_till_datetime}'
             AND (src_user.owner_id = #{correct_owner_id} OR dst_user.owner_id = #{correct_owner_id})"
          end

    if current_user.show_only_assigned_users.to_i == 1
      cond << " AND (src_user.responsible_accountant_id = #{current_user_id} OR dst_user.responsible_accountant_id = #{current_user_id})"
    end

    @find_rec_size = Recording.
      joins('LEFT JOIN devices as src ON (src.id = recordings.src_device_id)').
      joins('LEFT JOIN devices as dst ON (dst.id = recordings.dst_device_id)').
      joins('LEFT JOIN users src_user ON (src_user.id = src.user_id)').
      joins('LEFT JOIN users dst_user ON (dst_user.id = dst.user_id)').
      where(cond).count

    session[:delete_by_date] = true
    session[:recordings_delete_cond] = cond
  end

  def check_recordings_size
    return unless !admin? && @find_rec_size.to_i > 4000
    flash[:notice] = _('Too_many_recordings_for_bulk_delete')
    redirect_to(action: :bulk_management, s_user: params[:s_user], s_user_id: params[:s_user_id],
      recordings_action_device: params[:rec_device],
      recordings_action_date: params[:rec_date],
      s_device: params[:s_device])
  end

  def find_user_params_user_id
    @user = User.where(id: params[:user_id].to_i).first
    unless @user
      flash[:notice] = _('User_was_not_found')
      redirect_to(:root) && (return false)
    end
  end
end
