# The locationrule class is responsible for location rules
class Locationrule < ActiveRecord::Base

  attr_accessible :id, :location_id, :name, :enabled, :cut, :add, :minlen, :maxlen
  attr_accessible :lr_type, :lcr_id, :tariff_id, :did_id, :device_id, :src_cut, :src_add

  attr_protected

  belongs_to :location
  belongs_to :tariff
  belongs_to :lcr
  belongs_to :did
  belongs_to :device
  belongs_to :locationgroup

  before_save :loca_before_save
  before_save :trim_attributes

  def loca_before_save
    current = User.current.try(:usertype).to_s == 'accountant' ? User.where(id: 0).first : User.current
    if current
      usertype = current.usertype
      if %w[admin accountant].include?(usertype)
        uid = 0
      else
        uid = User.current.id
      end
      if !%w[admin accountant].include?(usertype)
        unless location.user_id == uid
          errors.add(:location, _('Location_error'))
          return false
        end
      end
    end
    if lr_type == 'combined' && ((cut.blank? && add.blank?) || (src_add.blank? && src_cut.blank? && locationgroup_id == 0))
      errors.add(:cut_add, _('Cut_and_Add_cannot_be_empty'))
      return false
    end
    if cut.blank? && add.blank? && lr_type != 'combined'
      errors.add(:cut_add, _('Cut_and_Add_cannot_be_empty'))
      return false
    end
    if device && device.belongs_to_provider?
      errors.add(:device, _('Cannot_assign_device'))
      return false
    end

    if (device && device.user.owner_id != current.id && current.is_reseller?) ||
       (!device && device_id && device_id != -1)
      errors.add(:device_not_found, _('Device_not_found'))
      return false
    end

    if (!lcr && lcr_id && lcr_id != -1) ||
       (lcr && lcr.user_id != current.id && current.is_reseller? && current.own_providers == 1)
      errors.add(:lcr_not_found, _('Lcr_was_not_found'))
      return false
    end

    if lcr && current.is_reseller? && current.own_providers == 0
      errors.add(:cannot_assign_lcr, _('Cannot_assign_lcr'))
      return false
    end

    if did && current.is_reseller?
      errors.add(:cannot_assign_did, _('Cannot_assign_did'))
      return false
    end

    if (tariff && tariff.owner_id != current.id) || (!tariff && tariff_id && tariff_id != -1)
      errors.add(:tariff_not_found, _('Tariff_was_not_found'))
      return false
    end

    if (locationgroup && locationgroup.owner_id != current.id) || (!locationgroup && locationgroup_id && locationgroup_id != 0)
      errors.add(:location_group_not_found, _('Location_Group_was_not_found'))
      return false
    end
  end

  def self.create_by(params, did, api = 0)
    rule = self.new()
    rules = %w[name lr_type location_id cut add src_cut src_add]
    rules_present = %w[minlen maxlen src_minlen src_maxlen]
    unnecessary_rules = ((params[:combined_source].to_i == 1) || %w[dst src].include?(params[:lr_type].to_s)) ? %w[src_cut src_add src_maxlen src_minlen] : []

    (rules - unnecessary_rules).each do |key|
      rule.send("#{key}=", params[key.to_sym]) if params[key.to_sym]
    end

    (rules_present - unnecessary_rules).each do |key|
      rule.send("#{key}=", params[key.to_sym]) if params[key.to_sym].present?
    end

    if params[:location_group].present? && params[:combined_source].to_i == 1 && rule.lr_type == 'combined'
      rule.locationgroup_id = params[:location_group].to_i
    end

    rule.enabled = 1
    rule.tariff_id = params[:tariff] if params[:tariff]
    rule.lcr_id = params[:lcr] if params[:lcr]
    rule.change_callerid_name = params[:change_callerid_name].to_i if rule.lr_type != 'dst'

    rule.did_id = did.id if did
    if api == 1
      rule.device_id = params[:device_id] if params[:device_id] && params[:device_id].to_i > 0
    else
      rule.device_id = params[:device_id_from_js] if params[:device_id_from_js] && params[:device_id_from_js].to_i > 0
      if rule.lr_type == 'combined'
        rule.device_id = params[:com_device_id_from_js] if params[:com_device_id_from_js] && params[:com_device_id_from_js].to_i > 0
      else
        rule.device_id = params[:device_id_from_js] if params[:device_id_from_js] && params[:device_id_from_js].to_i > 0
      end
    end
    return rule
  end

  def self.create_by_rule(rules, loc)
    rule = self.new({name: rules.name, enabled: 1, lr_type: rules.lr_type})
    rule.location_id = loc.id
    rule.cut = rules.cut if rules.cut
    rule.add = rules.add if rules.add
    if rules.lr_type == 'combined' && rules.locationgroup_id.to_i == 0
      rule.src_cut = rules.src_cut if rules.src_cut
      rule.src_add = rules.src_add if rules.src_add
      rule.src_minlen = rules.src_minlen if rules.src_minlen.present?
      rule.src_maxlen = rules.src_maxlen if rules.src_maxlen.present?
    end
    rule.change_callerid_name = rules.change_callerid_name if rules.change_callerid_name
    rule.minlen = rules.minlen if !rules.minlen.blank?
    rule.maxlen = rules.maxlen if !rules.maxlen.blank?
    return rule
  end

  def update_by(params, did)
    rules = %w[name cut add src_cut src_add]
    rules_present = %w[minlen maxlen src_minlen src_maxlen]
    unnecessary_rules = ((params[:combined_source].to_i == 1) || %w[dst src].include?(self.lr_type)) ? %w[src_cut src_add src_maxlen src_minlen] : []
    (rules - unnecessary_rules).each do |key|
      self.send("#{key}=", params[key.to_sym]) if params[key.to_sym]
    end
    (rules_present - unnecessary_rules).each do |key|
      self.send("#{key}=", params[key.to_sym]) if params[key.to_sym].present?
    end
    if params[:location_group].present? && params[:combined_source].to_i == 1 && self.lr_type == 'combined'
      self.locationgroup_id = params[:location_group].to_i
    else
      self.locationgroup_id = 0
    end
    self.tariff_id = params[:tariff] if params[:tariff]
    self.lcr_id = params[:lcr] if params[:lcr]
    self.change_callerid_name = params[:change_callerid_name].to_i if self.lr_type != 'dst'

    self.enabled = params[:enabled].to_i if params[:enabled] && (params[:enabled].to_i == 1 || params[:enabled].to_i == 0)

    self.did_id = did ? did.id : ''
    if params[:user].to_i == -1
      self.device_id = ''
    else
      self.device_id = params[:s_device] ? params[:s_device] : (params[:device_id_from_js] if params[:device_id_from_js])
    end
  end

  def change_status
    st = ' '
    if self.enabled == 0
      self.enabled = 1; st =_('Rule_enabled')
    else
      self.enabled = 0; st = _('Rule_disabled')
    end
    return st
  end

  def trim_attributes
    attrs = [self.cut, self.add, self.src_cut, self.src_add]
    attrs.each {|attribute| attribute.try(:gsub!, /\s/, '')}
  end

  validates_uniqueness_of :cut, scope: [:add, :location_id], message: _('Rule_Must_Be_Unique'), if: :check_min_and_max
  validates_presence_of :name, message: _('Rule_must_have_name')

  def check_min_and_max
    if lr_type.to_s == 'combined'
      Locationrule.where(['NOT ((? < minlen AND ? < minlen) OR '\
        '(? > maxlen AND ? > maxlen) OR (? < src_minlen AND ? < src_minlen) '\
        'OR (? > src_maxlen AND ? > src_maxlen)) AND location_id = ? AND '\
        'locationrules.add = ? AND cut = ? AND ((locationrules.src_add = ? AND src_cut = ? AND locationgroup_id <= 0) OR '\
        '(locationgroup_id > 0 AND locationgroup_id = ?)) AND id != ? AND lr_type = ?',
        minlen, maxlen, minlen, maxlen, src_minlen, src_maxlen, src_minlen, src_maxlen,
        location_id, add, cut, src_add, src_cut, locationgroup_id, id.to_i, lr_type]).present?
    else
      Locationrule.where(['NOT ((? < minlen AND ? < minlen) OR (? > maxlen and ? > maxlen ) ) AND location_id = ? AND locationrules.add = ? and cut = ? AND id != ? AND lr_type = ?', minlen, maxlen, minlen, maxlen, location_id, add, cut, id.to_i, lr_type]).size.to_i > 0
    end
  end

  def self.update_batch(batch)
    updatable = %w[name enabled cut add minlen maxlen lcr_id tariff_id
                   did_id device_id change_callerid_name src_cut src_add src_minlen src_maxlen locationgroup_id]
    relations = %w[lcr_id tariff_id did_id device_id]
    non_empty = %w[minlen maxlen]

    batch.map do |lr_id, lr_attrs|
      attrs = lr_attrs.slice(*updatable).reject do |key, val|
        non_empty.include?(key) && !(val.to_s =~ /^[0-9]+$/)
      end


      attrs.each do |key, val|
        attrs[key] = nil if relations.include?(key) && val.to_i <= 0
      end
      if lr_attrs[:combined_source].to_i != 1
        attrs[:locationgroup_id] = 0
      end
      rule = update(lr_id, attrs)
      rule.assign_attributes(attrs)
      rule
    end
  end

  def lr_global?
    location_id == 1
  end

  def lr_type_name
    g_lr_type =  lr_global? ? 'Global ' : ''
    case lr_type
      when 'dst'
        g_lr_type + 'Destination'
      when 'src'
        g_lr_type + 'CallerID'
      else
        g_lr_type + 'Combined'
    end
  end

  def self.content_columns
    @content_columns = columns
  end

  def create_copy(location_id = nil)
    loc = Location.where(id: location_id).first if location_id
    if loc && loc.user_id != self.location.user_id && self.location.user_id == 0
      loc_rule_copy = Locationrule.create_by_rule(self, loc)
    else
      loc_rule_copy = self.dup
      loc_rule_copy.location_id = location_id if location_id
      loc_rule_copy.id = nil
    end
    loc_rule_copy.save
    loc_rule_copy
  end
end
