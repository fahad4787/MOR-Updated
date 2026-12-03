# The locationgroups controller is responsible for Locationgroups manage
class LocationgroupsController < ApplicationController
  layout 'callc'
  before_action :authorize
  before_action :check_post_method, only: %i[add update rule_add rule_destroy rule_update]
  before_action :find_location_group, only: %i[destroy rules edit update]
  before_action :find_rule, only: %i[rule_destroy rule_edit rule_update]
  before_action -> { accountant_access_denied('', %w[add edit update destroy rule_add rule_destroy rule_edit rule_update], 'manage_locations') }

  def list
    @page_title = _('Location_groups')
    @location_groups = corrected_current_user.locationgroups
  end

  def add
    loc = Locationgroup.new(name: params[:name], owner_id: corrected_user_id)
    loc.save ? flash[:status] = _('Location_added') : flash_errors_for(_('Please_enter_name'), loc)
    redirect_to(action: :list) && (return false)
  end

  def edit
    @page_title = _('Location_group_edit') + ': ' + @location_group.name
    @page_icon  = 'edit.png'
  end

  def update
    @location_group.name = params[:name].to_s.strip
    if @location_group.save
      flash[:status] = _('Location_group_updated')
    else
      flash_errors_for(_('Location_group_not_updated'), @location_group)
    end
    redirect_to(action: :list) && (return false)
  end

  def destroy
    if @location_group.destroy_all
      flash[:status] = _('Location_group_deleted')
    else
      flash_errors_for(_('Location_group_was_not_deleted'), @location_group)
    end
    redirect_to(action: :list) && (return false)
  end

  def rules
    @page_title = _('Location_group_rules')
    @page_icon = 'page_white_gear.png'
    @rules = @location_group.locationgroup_rules
  end

  def rule_add
    params[:rule][:locationgroup_id] = params[:id]
    rule = LocationgroupRule.new
    rule.update_by(rule_add_permitted)
    if rule.save
      flash[:status] = _('Rule_added')
    else
      flash_errors_for(_('Rule_was_not_added'), rule)
    end
    redirect_to(action: :rules, id: params[:id]) && (return false)
  end

  def rule_destroy
    location_group_id = @rule.locationgroup_id
    flash[:status] = _('Location_group_deleted') if @rule.destroy
    redirect_to(action: :rules, id: location_group_id) && (return false)
  end

  def rule_edit
    @page_title = _('Rule_edit') + ': ' + @rule.name
    @page_icon  = 'edit.png'
  end

  def rule_update
    @rule.update_by(rule_add_permitted)
    if @rule.save
      flash[:status] = _('Rule_updated')
    else
      flash_errors_for(_('Rule_not_updated'), @rule)
    end
    redirect_to(action: :rules, id: @rule.locationgroup_id.to_i) && (return false)
  end

  private

  def find_location_group
    @location_group = corrected_current_user.locationgroups.where(id: params[:id]).first
    unless @location_group
      flash[:notice] = _('Location_group_was_not_found')
      redirect_to(action: :list) && (return false)
    end
  end

  def find_rule
    @rule = LocationgroupRule.where(id: params[:id]).first
    unless @rule && @rule.locationgroup.owner_id == corrected_current_user.id
      flash[:notice] = _('Location_group_rule_was_not_found')
      redirect_to(action: :list) && (return false)
    end
  end

  def rule_add_permitted
    params.require(:rule).permit(*%i[name src_cut src_add src_minlen src_maxlen locationgroup_id])
  end
end