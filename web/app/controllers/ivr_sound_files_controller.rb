# -*- encoding : utf-8 -*-
# MOR Interactive Voice Response sound files.
class IvrSoundFilesController < ApplicationController

  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize

  before_action :find_ivr_voice, only: [:create]
  before_action :find_ivr_sound_file, only: [:destroy, :play_sound, :edit, :update]
  before_action :check_reseller
  before_action :acc_can_read?, if: :accountant?
  before_action :acc_can_write?, if: :accountant?, only: %i[new create update destroy]

  def new
    @page_title = _('New_IVR_Sound_File')
    @page_icon = 'add.png'
    @id = params[:id]
  end

  # Before filter variables: @voice
  def create
    @sound = IvrSoundFile.new({ivr_voice_id: params[:id], description: params[:description]})

    notice, name = Audio.create_file(params[:file], @voice, '/var/lib/asterisk/sounds/mor/ivr_voices/')
    if notice.blank?
      @sound.path = name + '.wav'
      @sound.size = params[:file].size.to_i
      if @sound.save
        flash[:status] = _('Sound_File_Was_Uploaded')
      else
        flash_errors_for(_('File_Not_Uploaded'), @sound)
      end
    else
      flash[:notice] = notice
    end
    redirect_to controller: :ivrvoices, action: :edit, id: params[:id]
  end

  # @file set in before_action (find_ivr_sound_file)
  def destroy
    @voice = @file.voice

    if @file.readonly.to_i == 1
      flash[:notice] = _('Dont_be_so_smart')
      redirect_to(controller: :ivrvoices, action: :edit, id: @voice.id) && (return false)
    end

    queue = AstQueue.where("announce = #{@file.id} OR join_announcement = #{@file.id}").all
    queue_announcements = QueuePeriodicAnnouncement.where(ivr_sound_files_id: @file.id).all
    if !IvrAction.where(["name = 'Playback' and data2 = ?", @file.path]).first && queue.blank? && queue_announcements.blank?

      @file.destroy_with_file
      flash[:status] = _('Sound_File_Deleted')
    elsif !queue.blank?
      notice = _('Sound_file_assigned_to_queues')
    elsif !queue_announcements.blank?
      notice = _('Sound_file_assigned_to_queues_announcement')
    else
      notice = _('Sound_File_Can_Not_Be_Deleted_In_Use')
    end

    flash[:notice] = notice if notice.present?
    redirect_to controller: :ivrvoices, action: :edit, id: @voice.id
  end

  #
  # @file set in before_action (find_ivr_sound_file)
  #
  def play_sound
    @voice = @file.voice
    @dir = Confline.get_value('IVR_Voice_Dir')
    @title = Confline.get_value('Admin_Browser_Title')
    dst = @dir + @voice.voice + '/' + @file.path
    @dst = Web_Dir + '/ivr_voices/' + @voice.voice + '/' + @file.path
    if !File.exist?(dst)
      (redirect_to :root) && (return false)
    else
      render(layout: 'play_rec')
    end
  end

  #
  # @file set in before_action (find_ivr_sound_file)
  #
  def edit
    @page_title = _('Edit_IVR_Sound_File')
    @page_icon = 'edit.png'
  end

  #
  # @file set in before_action (find_ivr_sound_file)
  #
  def update
    if !IvrAction.where(["name = 'Playback' and data1 = ?", @file.path]).first
      @file.description = params[:description]
      @file.save
      flash[:status] = _('Sound_File_Updated')
    else
      flash_errors_for(_('Sound_File_Was_Not_Updated'), @file)
    end

    redirect_to controller: :ivrvoices, action: :edit, id: @file.ivr_voice_id
  end

  private

  def find_ivr_voice
    @voice = IvrVoice.find_by(user_id: correct_owner_id, id: params[:id])
    return if @voice

    flash[:notice] = _('Ivr_Voice_Was_Not_Found')
    (redirect_to :root) && (return false)
  end

  def find_ivr_sound_file
    @file = IvrSoundFile.find_by(user_id: correct_owner_id, id: params[:id])
    return if @file

    flash[:notice] = _('Ivr_Sound_File_Was_Not_Found')
    (redirect_to :root) && (return false)
  end

  def check_reseller
    if reseller? and current_user.own_providers.to_i == 0
      dont_be_so_smart
      redirect_to :root
    end
  end

  def acc_can_read?
    return if accountant_can_read?('manage_ivrvoices')
    not_authorized
  end

  def acc_can_write?
    return if accountant_can_write?('manage_ivrvoices')
    not_authorized
  end
end
