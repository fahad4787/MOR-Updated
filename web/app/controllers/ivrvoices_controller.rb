# -*- encoding : utf-8 -*-
# MOR Interactive Voice Response voices managing.
class IvrvoicesController < ApplicationController
  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize

  before_action :find_ivr_voice, only: [:update, :edit, :destroy]
  before_action :check_reseller
  before_action :check_sound_direction
  before_action :acc_can_read?, if: :accountant?
  before_action :acc_can_write?, if: :accountant?, only: %i[new create update destroy]

  def index
    @page_title = _('IVR_Voices')
    @page_icon = 'play.png'

    @options = session[:ivr_voices_options] || {}

    # Order
    order_params
    order_by_params

    order_by = ivr_voices_order_by(@options)
    @voices = IvrVoice.where(user_id: correct_owner_id).order(order_by)
    session[:ivr_voices_options] = @options
  end

  def order_params
    params_order_desc = params[:order_desc]
    @options[:order_desc] = if params_order_desc
                              params_order_desc.to_i
                            elsif !@options[:order_desc]
                              0
                            else
                              @options[:order_desc]
                            end
  end

   def order_by_params
    params_order_by = params[:order_by]
    @options[:order_by] = if params_order_by
                            params_order_by.to_s
                          elsif !@options[:order_by]
                            'voice'
                          else
                            @options[:order_by]
                          end
  end

  def ivr_voices_order_by(options)
    order_by =  case options[:order_by].to_s.strip
                when 'voice'
                  'ivr_voices.voice'
                when 'description'
                  'ivr_voices.description'
                else
                  'ivr_voices.voice'
                end

    if order_by.present?
      order_by << (options[:order_desc].to_i == 0 ? ' ASC' : ' DESC')
    end

    order_by
  end

  def sound_files
    @page_title = _('IVR_sound_files')
    @page_icon = 'play.png'
    @voices = IvrVoice.where(user_id: correct_owner_id)
    @sounds = IvrSoundFile.where(ivr_voice_id: @voices.pluck(:id))
  end

  def new
    @page_title = _('New_IVR_Voice')
    @page_icon = 'add.png'
  end

  def create
    ivr_voice = IvrVoice.new(params[:ivr])

    if ivr_voice.save
      flash[:status] = _('IVR_Voice_Created')
    else
      flash_errors_for(_('IVR_Voice_Not_Created'), ivr_voice)
    end
    redirect_to(action: :index) && (return false)
  end

  def destroy

    if @voice.readonly.to_i == 1
      flash[:notice] = _('Dont_be_so_smart')
      redirect_to(action: :index) && (return false)
    end
    voice = @voice.voice
    if !IvrAction.where("name = 'Change Voice' and data1 = '#{voice}'").first && !IvrAction.where("name = 'Playback' and data1 = '#{voice}'").first
      sounds = @voice.ivr_sound_files
      flag = true
      qu = 0
      qa = 0
      sounds.each do |sound|
        queue = AstQueue.where("announce = #{sound.id} OR join_announcement = #{sound.id}").first
        queue_announcements = QueuePeriodicAnnouncement.where(ivr_sound_files_id: sound.id).first
        if IvrAction.where("name = 'Playback' and data2 = '#{sound.path}'").first || queue.present? || queue_announcements.present?
          if queue.present?
            qu += 1
          elsif queue_announcements.present?
            qa += 1
          end
          flag = false
        end
      end
      if flag
        @voice.destroy_with_file
        flash[:status] = _('IVR_Voice_Deleted')
      elsif qu != 0
        notice = _('Can_Not_Delete_Some_Sound_File_Are_assigned_to_queues')
      elsif qa != 0
        notice = _('Can_Not_Delete_Some_Sound_File_Are_assigned_to_queues_announcement')
      else
        notice = _('Can_Not_Delete_Some_Sound_File_Are_In_Use')
      end

      flash[:notice] = notice if notice.present?
    else
      flash[:notice] = _('Can_Not_Delete_Voice_Is_In_Use')
    end
    redirect_to action: :index
  end

=begin
  Before filter variables: @voice
=end

  def edit
    @page_title = _('Edit_IVR_Voice')
    @page_icon = 'edit.png'
    @files = @voice.ivr_sound_files
  end

=begin
  Before filter variables: @voice
=end

  def update
    @voice.description = params[:voice][:description] if params[:voice]
    if @voice.save
      flash[:status] = _('IVR_Voice_Updated')
    else
      flash_errors_for(_('IVR_Voice_Not_Updated'), @voice)
    end
    redirect_to action: :index
  end

  private

  def find_ivr_voice
    @voice = IvrVoice.find_by(user_id: correct_owner_id, id: params[:id])
    return if @voice

    flash[:notice] = _('Ivr_Voice_Was_Not_Found')
    (redirect_to :root) && (return false)
  end

  def check_reseller
    if reseller? && current_user && current_user.own_providers.to_i == 0
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  def check_sound_direction
    dir = Confline.get_value('IVR_Voice_Dir')
    return if File.directory?(dir)

    flash[:notice] = "#{_('Cannot_access')}: #{dir}"
    (redirect_to :root) && (return false)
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
