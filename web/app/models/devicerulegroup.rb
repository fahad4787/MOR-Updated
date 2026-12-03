# The devicerulegroup class is responsible for Device Rule Groups.
class Devicerulegroup < ActiveRecord::Base
  attr_accessible :name, :owner_id
  has_many :devicerules, -> { order('name ASC') }
  has_many :devices
  belongs_to :user
  belongs_to :devicerule

  validates_presence_of :name, message: _('Name_cannot_be_blank')

  before_create :group_before_create

  def group_before_create
    current = User.current.try(:usertype).to_s == 'accountant' ? User.where(id: 0).first : User.current
    if current
      if current.usertype.to_s == 'admin'
        self.owner_id ||= current.id
      else
        self.owner_id = current.id
      end
    end
  end

  def destroy_all
    devicerules.each { |rule|
      rule.destroy
    }
    self.destroy
  end

  def create_clone
    device_clone = self.dup
    device_clone.id = nil
    device_clone.name = "#{name} - clone"
    device_clone.save

    devicerules.each do |dev_rules|
      dev_rules_clone = dev_rules.dup
      dev_rules_clone.id = nil
      dev_rules_clone.devicerulegroup_id = device_clone.id
      dev_rules_clone.save
    end
  end

  def update_by(params)
    self.name = params[:name].to_s.strip
    self.cut = params[:cut].to_s.strip if params[:cut]
    self.add = params[:add].to_s.strip if params[:add]
    self.minlen = params[:minlen].to_s.strip if !params[:minlen].empty?
    self.maxlen = params[:maxlen].to_s.strip if !params[:maxlen].empty?
    self.change_callerid_name = params[:change_callerid_name].to_i
  end

  def cut_eq_add
    cut == add
  end

  def change_status
    self.enabled ^= 1
  end

  def self.rule_groups_for_device_update(correct_owner_id)
    rule_groups = Devicerulegroup.where(['owner_id = ?', correct_owner_id]).order(:name)
  end
end
