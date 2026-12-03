# -*- encoding : utf-8 -*-
class IvrSoundFile< ActiveRecord::Base
  belongs_to :ivr_voice
  belongs_to :user

  attr_protected

  before_create :ivr_s_before_create

  after_create :moh_reload
  after_destroy :moh_reload

  def ivr_s_before_create
    curr = User.current
    self.user_id = curr.is_accountant? ? 0 : curr.id
  end

  def voice
    IvrVoice.where("id = #{self.ivr_voice_id}").first
  end

  def file_list(voice_id = nil)
    if voice_id
      res = all
    else
      res = where({:ivr_voice_id => voice_id}).all
    end

    res.blank? ? {} : res
  end

  def destroy_with_file
    Audio.rm_sound_file(Confline.get_value("IVR_Voice_Dir")+"/"+self.voice.voice+"/"+self.path)
    self.destroy
  end

  def nice_size
    ext = 'B'
    size = self.size.to_d
    if size > 1024
      size = size / 1024
      ext = 'KB'
    end

    if size > 1024
      size = size / 1024
      ext = 'MB'
    end

    if size > 1024
      size = size / 1024
      ext = 'GB'
    end

    sprintf("%.2f", size).to_s + " "+ ext.to_s
  end

  # The table has a column named 'readonly', which clashes with Rails' own readonly? method.
  # The old app hid it by overriding `columns`; Rails 7 needs ignored_columns for the same effect.
  self.ignored_columns += ['readonly']

  def self.readonly
    self[:readonly]
  end

  def self.readonly=(s)
    self[:readonly] = s
  end

  protected
  def validate_on_create
    file = IvrSoundFile.where("ivr_voice_id = \'#{ivr_voice_id}\' and path =\'#{path}\'").first
    errors.add(:path, "File already exists") if file
  end

  def moh_reload
     Moh.new.asterisk_moh_reload
  end
end
