# -*- encoding : utf-8 -*-
# Recorded users' calls, for Monitoring purposes
class Recording < ActiveRecord::Base
  attr_protected

  belongs_to :call, primary_key: 'uniqueid', foreign_key: 'uniqueid'
  belongs_to :user
  belongs_to :dst_user, class_name: 'User', foreign_key: 'dst_user_id'

  def destroy_all_data
    if local == 1
      # Delete from local server
      file_path = "/home/mor/public/recordings/#{uniqueid}.mp3"
      rm_cmd = "rm -f #{file_path} > /dev/null 2>&1"
      check_cmd = "ls #{file_path} > /dev/null 2>&1"
      MorLog.my_debug("Deleting Recording audio file:\nTime: #{Time.now}")
      MorLog.my_debug("Local File: #{uniqueid}.mp3\nUser ID: #{User.current_user.id}\nRecording ID: #{self.id}\n#{rm_cmd}")

      system(rm_cmd)
      MorLog.my_debug("Checking existence of Recording audio file - #{uniqueid}.mp3\n#{check_cmd}")
      cmd_result = system(check_cmd)
      MorLog.my_debug("Command result: '#{cmd_result}'")
      if cmd_result
        MorLog.my_debug "File was not deleted\n"
        return false
      else
        MorLog.my_debug "File was deleted successfully\n"
        destroy
      end
    else
      # Delete from remote server
      server = Confline.recordings_server
      server_login = server[:login]
      server_ip = server[:ip]
      server_port = server[:port]
      file_path = "/usr/local/mor/recordings/#{uniqueid}.mp3"
      rm_cmd = "rm -fr #{file_path} && ls #{file_path}"
      begin
        MorLog.my_debug("Deleting Recording audio file:\nTime: #{Time.now}")
        MorLog.my_debug("Remote File: #{uniqueid}.mp3\nUser ID: #{User.current_user.id}\nRecording ID: #{self.id}\n#{rm_cmd}")
        result = ''
        Net::SSH.start(
          server_ip.to_s, server_login.to_s, port: server_port.to_i, timeout: 10,
          keys: %w(/var/www/.ssh/id_rsa), auth_methods: %w(publickey)
          ) { |ssh| result = (ssh.exec!(rm_cmd)).to_s }

        MorLog.my_debug("Command execution in Server (IP: #{server_ip}) was successful")
        MorLog.my_debug("Checking existence of Recording audio file - #{uniqueid}.mp3")
        MorLog.my_debug("Command result: '#{result.strip}'")
        if result.strip == "ls: cannot access #{file_path}: No such file or directory"
          MorLog.my_debug "File was deleted successfully\n"
          destroy
        else
          MorLog.my_debug "File was not deleted\n"
          return false
        end
      rescue Net::SSH::Exception, SystemExit, ScriptError, StandardError => error
        MorLog.my_debug "Command execution in Server (IP: #{server_ip}) failed, error:\n #{error.message}"
        return false
      end
      check_cmd = "/usr/bin/ssh #{server_login}@#{server_ip} -p #{server_port} -f ls #{file_path} "
    end
  end

  # Recording mp3 file without path
  def mp3
    "#{uniqueid}.mp3"
  end

  def destroy_rec(session)
    session_user_id = session[:user_id].to_i
    message = ''

    return false unless [user_id, dst_user_id].include?(session_user_id)

    # Allow to delete when src/dst matches otherwise -> do invisible
    if user_id == dst_user_id || (user_id == session_user_id && visible_to_dst_user == 0) || (dst_user_id == session_user_id && visible_to_user == 0)
      if destroy_all_data
        message = _('Recording_was_destroyed')
      else
        message = _('Recording_was_not_destroyed')
      end
    else
      # Hide recording for src user because dst user still can see it
      if user_id == session_user_id && visible_to_dst_user == 1
        update_attribute(:visible_to_user, 0)
        message = _('Recording_was_destroyed')
      end

      # Hide recording for dst user because src user still can see it
      if dst_user_id == session_user_id && visible_to_user == 1
        update_attribute(:visible_to_dst_user, 0)
        message = _('Recording_was_destroyed')
      end
    end

    message
  end

  def check_if_file_exist
    if local == 1
      File.file?("/home/mor/public/recordings/#{uniqueid}.mp3")
    else
      # Selected downloads will be working with local recordings

      # server, server_port, server_user = Confline.get_value('Recordings_addon_IP').to_s,
      #     Confline.get_value('Recordings_addon_Port').to_s, Confline.get_value('Recordings_addon_Login').to_s
      #
      # file_path = "/usr/local/mor/recordings/#{uniqueid}.mp3"
      #
      # check_file = "/usr/bin/ssh #{server_user.to_s}@#{server.to_s} -p #{server_port.to_s} ls #{file_path} "
      # system(check_file)
      false
    end
  end

  def user
    User.where(id: user_id).first || User.where(id: dst_user_id).first
  end

  def play
    update_attribute(:played, 1)
  end

  def file_present?
    deleted.to_i == 0 && size.to_i > 0
  end

  def self.check_recording_presence(recordings)
    server_ip = Confline.recordings_server[:ip]
    ext_path = 'http://' + server_ip.to_s + '/recordings/'
    path = '/home/mor/public/recordings/'
    responses = []
    recordings.each do |rec_id|
      recording = Recording.where(id: rec_id.to_i).first
      response = Hash.new
      if recording.present?
        response[:id] = recording.id
        if check_presence_on_external_server(ext_path + recording.mp3.to_s) || File.file?(path + recording.mp3.to_s)
          response[:action] = 'view'
        elsif (recording.datetime + 15.minutes) < Time.zone.now
          response[:action] = 'failed'
        else
          response[:action] = 'loading'
        end
        responses << response
      end
    end
    responses
  end

  def self.check_presence_on_external_server(url)
    uri = URI(url)
    request = Net::HTTP.new uri.host
    response= request.request_head uri.path
    return response.code.to_i == 200
  rescue StandardError => error
    MorLog.my_debug '[ERROR]*check_presence_on_external_server ' + error.message.to_s
    false
  end

  def self.total_recordings_size(user)
    size = 0
    if user.is_reseller?
      sql = "SELECT SUM(size) FROM recordings " \
        "LEFT JOIN users AS src_user ON (src_user.id = recordings.user_id) " \
        "LEFT JOIN users AS dst_user ON (dst_user.id = recordings.dst_user_id) " \
        "WHERE src_user.owner_id = #{user.id} OR dst_user.owner_id = #{user.id}"
      size = ActiveRecord::Base.connection.select_value(sql).to_d
    else
      size = select("SUM(size) AS 'total_size'").where("(user_id = #{user.id} OR dst_user_id = #{user.id}) AND deleted = 0").all[0]['total_size'].to_d
    end
    size
  end

  def self.file_name_setting_names
    %w[
        recordings_addon_show_in_file_name_date_time recordings_addon_show_in_file_name_from_user
        recordings_addon_show_in_file_name_source_number recordings_addon_show_in_file_name_to_user
        recordings_addon_show_in_file_name_destination_number recordings_addon_show_in_file_name_uniqueid
    ]
  end

  def recordings_addon_show_in_file_name_date_time
    datetime.try(:strftime, '%Y%m%d-%H%M%S').to_s
  end

  def recordings_addon_show_in_file_name_from_user
    user.try(:nice_name).to_s.gsub(' ', '_').to_s
  end

  def recordings_addon_show_in_file_name_source_number
    (call.try(:src) || src).to_s
  end

  def recordings_addon_show_in_file_name_to_user
    dst_user.try(:nice_name).to_s.gsub(' ', '_').to_s
  end

  def recordings_addon_show_in_file_name_destination_number
    (call.try(:dst) || dst).to_s
  end

  def recordings_addon_show_in_file_name_uniqueid
    "[#{uniqueid}]"
  end

  def nice_file_name
    rec_name = []

    Recording.file_name_setting_names.each do |setting_name|
      if Confline.get_value(setting_name).to_i == 1
        rec_name << send(setting_name)
      end
    end

    (rec_name.present? ? rec_name.join('_') : uniqueid).to_s << '.mp3'
  end
end
