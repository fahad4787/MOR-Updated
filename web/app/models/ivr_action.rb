# -*- encoding : utf-8 -*-
class IvrAction < ActiveRecord::Base
  belongs_to :ivr_block

  attr_protected

 def clear_data_fields
    self.data1 = ''
    self.data2 = ''
    self.data3 = ''
    self.data4 = ''
    self.data5 = ''
   self.data6 = ''
  end

  def set_action_data(params)
    data = params[:data]
    case params[:number]
      when '2'
        self.data2 = data
      when '3'
        self.data3 = data
      when '4'
        self.data4 = data
      when '5'
        self.data5 = data
      when '6'
        self.data6 = data
      else
        if name != 'Security Code' || (name == 'Security Code' && data.length <= 10 && data =~ /^[0-9]+$/)
          self.data1 = data
        end
    end
  end

  def set_sound_file(user)
    if self.name =~ /Playback|Dial Extension/
      if !self.data1.blank?
        file = user.ivr_sound_files.joins('LEFT JOIN ivr_voices ON (ivr_voices.id = ivr_sound_files.ivr_voice_id)')
                                   .where(['ivr_voices.voice = ?', self.data1]).first
      end
      self.data2 = file ? file.path.to_s : ''
    end
  end

  def set_transfer_data(user)
    if name == 'Transfer To' || name == 'Conditional Transfer'
      case data1
      when 'IVR'
        ivr = user.ivrs.first
        self.data2 = ivr ? ivr.start_block_id : 0
      when 'DID'
        did = user.load_dids({first: true, conditions: "status = 'active'"})
        self.data2 = did ? did.did : 0
      when 'Device'
        device = Device.find_by_sql("SELECT devices.id as id, users.first_name as first_name, users.last_name as last_name, devices.device_type as dev_type, devices.name as dev_name, devices.extension as dev_extension FROM devices LEFT JOIN users ON (devices.user_id = users.id) WHERE devices.user_id > -1 AND users.owner_id = #{user.id}")
        self.data2 = device[0] ? device[0].id : 0
      when 'Block'
        block = self.ivr_block.ivr.start_block_id
        self.data2 = block ? block : 0
      when 'Extension'
        pbx_pools = PbxPool.where("owner_id = #{User.current.get_correct_owner_id} OR id = 1").all.to_a
        self.data3 = pbx_pools[0] ? pbx_pools[0].id : 0
      end
    end
  end

  def update_action_data(user)
    case self.name
      when /Playback|Dial Extension/
        voice = user.ivr_voices.first
        self.data1 = (voice && self.name != 'Dial Extension') ? voice.voice : ''
        if !self.data1.blank?
          sound_file = user.ivr_sound_files.joins('LEFT JOIN ivr_voices ON (ivr_voices.id = ivr_sound_files.ivr_voice_id)').where('ivr_voices.voice = ?', data1).first
        end
        self.data2 = sound_file ? sound_file.path.to_s : ''
      when 'Delay'
        self.data1 = 0
      when 'Change Voice'
        self.data1 = user.ivr_voices.first ? user.ivr_voices.first.voice.to_s : ''
      when 'Hangup'
        self.data1 = 'Busy'
      when /Transfer To|Conditional Transfer/
        self.data1 ='IVR'
        self.data2 = user.ivrs.first.id
        self.data4 = '1'
      when 'Debug'
        self.data1 = "#{self.ivr_block.name}_was_reached."
      when 'Set Accountcode'
        self.data1 = user.load_users_devices(first: true, conditions: 'user_id > -1', order: 'devices.id').id
      when 'Mor'
      when 'Change CallerID (Number)'
        self.data1 = 0
      when 'Security Code'
        self.data1 = 'undefined'
        self.data2 = ivr_block.try(:id)
    end
  end

  def update_data_1(current_user, params)
    set_action_data(params)
    data = params[:data]
    self.data1 = (data.to_i > 0) ? data.to_i : 2 if name == 'Delay'

    set_transfer_data(current_user) if data.to_i <= 1
    set_sound_file(current_user)

    if name == 'Change CallerID (Number)'
      self.data1 = data.gsub(/\"|\'/, '')
    end
  end
end
