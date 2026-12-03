# -*- encoding : utf-8 -*-
class Dialplan < ActiveRecord::Base
  attr_protected

  has_one :ivr_sound_file
  has_many :dids, :class_name => 'Did', :foreign_key => 'dialplan_id'
  belongs_to :user

  before_save :dp_before_save
  before_save :validate_extension
  before_destroy :check_associations

  def dp_before_save
    self.user_id = User.current.usertype == "accountant" ? 0 : User.current.id
  end

  def ringgroup
    Ringgroup.where(id: data1).first
  end

  #  def dids
  #     Did.find(:all, :conditions => "dialplan_id = #{self.id}")
  #  end

  def destroy_all
    deleted = false
    if self.destroy
      if self.dptype == 'ivr'
        Extline.delete_all("exten = 'dialplan#{self.id}'")
      end
      Extline.delete_all(["exten = ?", "dp#{self.id}"])
      deleted = true
    end
  end

  def pbxfunction

    pf = nil
    pf = Pbxfunction.find(self.data1) if self.data1 and self.data1.to_i > 0
    pf

  end

  def regenerate_ivr_dialplan()
    if self.dptype == 'ivr'
      Extline.delete_all("exten = 'dialplan#{self.id}'")

      # First debug line
      dialplan = self
      context = 'mor'
      exten = "dialplan#{dialplan.id}"
      appdata = "Dial Plan #{dialplan.id} reached"
      Extline.mcreate(context, '1', 'NoOp', appdata, exten, '0')

      # First IVR
      if dialplan['data2'].to_i != 0
        ivr1 = Ivr.where("id = #{dialplan['data2'].to_i}").first
        app = 'GotoIfTime'
        if dialplan['data1'].to_i != 0
          t = IvrTimeperiod.where("id = #{dialplan['data1'].to_i}").first
          timezone = dialplan['data8'].to_s
          appdata = t.gotoiftime_range(timezone)
          appdata +="?ivr_block#{ivr1.start_block_id}|s|1"
        else
          appdata = "*|*|*|*?ivr_block#{ivr1.start_block_id}|s|1"
        end
      else
        app = 'NoOp'
        appdata = 'First_Block_Not_Set'
      end
      Extline.mcreate(context, '2', app, appdata, exten, '0')

      # Second IVR
      if dialplan['data4'].to_i != 0
        ivr2 = Ivr.where("id = #{dialplan['data4'].to_i}").first
        app = 'GotoIfTime'
        if dialplan["data3"].to_i != 0
          t = IvrTimeperiod.where("id = #{dialplan['data3'].to_i}").first
          timezone = dialplan['data9'].to_s
          appdata = t.gotoiftime_range(timezone)
          appdata +="?ivr_block#{ivr2.start_block_id}|s|1"
        else
          appdata = "*|*|*|*?ivr_block#{ivr2.start_block_id}|s|1"
        end
      else
        app = 'NoOp'
        appdata = 'Second_Block_Not_Set'
      end
      Extline.mcreate(context, '3', app, appdata, exten, '0')

      # Third IVR
      if dialplan['data6'].to_i != 0
        ivr3 = Ivr.where("id = #{dialplan['data6'].to_i}").first
        app = 'GotoIfTime'
        if dialplan['data5'].to_i != 0
          t = IvrTimeperiod.where("id = #{dialplan['data5'].to_i}").first
          timezone = dialplan['data10'].to_s
          appdata = t.gotoiftime_range(timezone)
          appdata +="?ivr_block#{ivr3.start_block_id}|s|1"
        else
          appdata = "*|*|*|*?ivr_block#{ivr3.start_block_id}|s|1"
        end
      else
        app = 'NoOp'
        appdata = 'Third_Block_Not_Set'
      end
      Extline.mcreate(context, '4', app, appdata, exten, '0')

      # Fourth - default IVR
      if dialplan['data7'].to_i != 0
        ivr4 = Ivr.where("id = #{dialplan['data7'].to_i}").first
        app = 'Goto'
        appdata = "ivr_block#{ivr4.start_block_id}|s|1"
      else
        app = 'NoOp'
        appdata = 'Default_Block_Not_Set'
      end
      Extline.mcreate(context, '5', app, appdata, exten, '0')

      servers = Server.where(:server_type => 'asterisk').all
      servers.each { |server| server.ami_cmd('extensions reload') }
    end
  end

  def type_id=(value)
    self.data1 = value
  end

  def ext=(value)
    self.data2 = value
  end

  def currency=(value)
    self.data3 = value
  end

  def language=(value)
    self.data4 = value
  end

  def sound_file_name
    sf = IvrSoundFile.includes(:ivr_voice).where(:id => self.sound_file_id).references(:ivr_voice).first
    return (sf) ? "#{sf.ivr_voice.voice}/#{sf.path}" : ""
  end

=begin
  'Tell time' status depends on whether to to tell time and whether to tell seconds.

  *Params*
  +tell_time+ - number specifying whether to tell time
  +tell_hours+ - number specifying wheter to tell hours
  +tell_seconds+ - number specifying wheter to tell seconds

  *Returns*
  Integer number depending on params returns 0, 1, 2, 3 or 4.
=end
  def tell_time_status(tell_time=0, tell_hours=0, tell_seconds=0)
    if tell_time.to_i == 0
      return 0
    elsif (tell_hours.to_i == 1 && tell_seconds.to_i == 1)
      return 4
    elsif tell_seconds.to_i == 1
      return 2
    elsif tell_hours.to_i == 1
      return 3
    else
      return 1
    end
  end

=begin
  *Returns*
  false or true depending on whether to tell time or not
=end
  def tell_time
    self.data3 == "1" or self.data3 == "4"
  end

=begin
  *Returns*
  false or true depending on whether to tell seconds or not
=end
  def tell_sec
    self.data3 == "2" or self.data3 == "4"
  end

  def tell_hour
    self.data3 == "3" or self.data3 == "4"
  end

  def Dialplan.change_tell_balance_value(value)
    dls = Dialplan.where('dptype = "quickforwarddids"').all
    if dls and dls.size.to_i > 0
      for d in dls
        d.data1 = value
        d.save
      end
    end
  end

  def Dialplan.change_tell_time_value(value)
    dls = Dialplan.where('dptype = "quickforwarddids"').all
    if dls and dls.size.to_i > 0
      for d in dls
        d.data2 = value
        d.save
      end
    end
  end

  def self.new_pin_auth_dp

    return if Dialplan.where(:dptype => 'authbypin').first

    dp = Dialplan.new
    dp.name = "Authenticate by PIN Dial-Plan"
    dp.dptype = "authbypin"
    dp.save

    dp_ext = "dp"+dp.id.to_s

    # dp extlines

    Extline.mcreate(Default_Context, 1, "Set", "STEP=0", dp_ext, 0)
    Extline.mcreate(Default_Context, 2, "Set", "MOR_AUTH_BY_PIN=1", dp_ext, 0)
    Extline.mcreate(Default_Context, 3, "Set", "MOR_AUTH_BY_PIN_TRY_TIMES=3", dp_ext, 0)
    Extline.mcreate(Default_Context, 4, "mor", "", dp_ext, 0)
    Extline.mcreate(Default_Context, 5, "Set", "STEP=$[${STEP}+1]", dp_ext, 0)
    Extline.mcreate(Default_Context, 6, "GotoIf", "$[$[\"${DIALSTATUS}\" != \"ANSWERED\"] && $[${STEP} < 3]]]?7:9  ", dp_ext, 0)
    Extline.mcreate(Default_Context, 7, "Playback", "mor/morcc_unreachable", dp_ext, 0)
    Extline.mcreate(Default_Context, 8, "Goto", "2", dp_ext, 0)
    Extline.mcreate(Default_Context, 9, "Hangup", "", dp_ext, 0)
  end

  def self.create_dialplan_for_pbx(pbxfunction, params, current_user)
    dialplan = Dialplan.new({:name => params[:name], :dptype => "pbxfunction", :data1 => params[:type_id], :data2 => params[:ext], pbx_pool_id: params[:pbx_pool_id]})

    pf_type = pbxfunction.pf_type

    if pbxfunction and pf_type == "tell_balance"
      def_currency = Currency.find(1)
      dialplan.data3 = def_currency.name if def_currency
      dialplan.data4 = "en"
      dialplan.data5 = "user"
    end

    if pbxfunction and pf_type == "use_voucher"
      def_currency = Currency.find(1)
      dialplan.data3 = def_currency.name if def_currency
      dialplan.data4 = "en"
    end

    if pbxfunction and pf_type == "external_did"
      dialplan.data5 = current_user.id
    end
    dialplan
  end

  def fabricate(params)
    #IVR update logic is pretty narrow, no need for a separate class.
    if dptype == 'ivr'
      self.assign_attributes(params[:dialplan])
    else
      #Creates an instance of a fabricator(a.k.a. constructor)
      fabricator = "Dialplans::#{dptype.capitalize}".constantize.new(self)

      fabricator.fabricate(params)
    end
  end

  def check_associations
    if self.dptype != 'ivr'
      if self.dids.present?
        self.errors.add(:base, _('Dialplan_is_assigned_to_did_cant_delete'))
      elsif self.dptype == 'authbypin' && self.data7.to_i > 0
        self.errors.add(:base, _('Calling_card_dialplan_is_assigned_to_this_dialpan'))
      elsif self.dptype == 'callingcard' && Dialplan.where(dptype: 'authbypin', data7: self.id).size.to_i > 0
        self.errors.add(:base, _('Dialplan_is_associated_with_other_dialplans'))
      end
    end
    self.errors.empty?
  end

  def list_extlines_ivrs
    ivr1 = User.current.ivrs.where("id = #{self.data2}").first if self.data2.present?
    ivr2 = User.current.ivrs.where("id = #{self.data4}").first if self.data4.present?
    ivr3 = User.current.ivrs.where("id = #{self.data6}").first if self.data6.present?
    ivr4 = User.current.ivrs.where("id = #{self.data7}").first if self.data7.present?
    [ivr1, ivr2, ivr3, ivr4]
  end

  def validate_extension
    if self.dptype == 'pbxfunction'
      # Prevents from checking extension agains itself when updating
      where_clause = self.id.present? ? "appdata != 'MOR_DP_ID=#{self.id}' AND appdata != 'MOR_DP_ID=\"#{self.id}\"' AND priority = 1" : ''

      used_extension_in_pool = Extline.where(context: self.generate_context, exten: self.data2).where(where_clause).first
      if used_extension_in_pool.present?
        self.errors.add(:base, _('Extension_and_PBX_Pool_is_used'))
        false
      end
    end
  end

  def generate_context
    self.pbx_pool_id.present? && self.pbx_pool_id.to_i != 1 ? 'pool_' + self.pbx_pool_id + '_mor_local' : 'mor_local'
  end

  def pbx_pool_id=(pool)
      self.data6 = pool if self.dptype == 'pbxfunction'
  end

  def pbx_pool_id
    data6 if self.dptype == 'pbxfunction'
  end

  def extlines_list
    Extline.where(["exten = ? AND context = ?", self.data2, self.generate_context]).all
  end

  def dialplan_change(params, queue)
      self.data2 = params[:queue][:extension].to_s if params[:queue][:extension]
      self.data6 = queue.try(:pbx_pool_id).to_i
      self.name = params[:queue][:name].to_s if params[:queue][:name]
  end
end
