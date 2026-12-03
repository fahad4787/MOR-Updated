# -*- encoding : utf-8 -*-
# Organized list of known CallerIDs.
class PhonebooksController < ApplicationController
  WIKI_HELP_LINK = 'http://wiki.kolmisoft.com/index.php/PhoneBook'
  layout 'callc'

  before_action :access_denied, only: [:list, :add_new, :edit, :destroy], if: -> { !(user? || admin? || accountant?) }
  before_action :check_pbx_addon, only: [:list, :edit]
  before_action :authorize
  before_action :check_post_method, only: [:destroy, :update]
  before_action :check_localization
  before_action :find_phonebook, only: [:update, :edit, :destroy]
  before_action :new_phonebook, only: [:list, :add_new]
  before_action -> { accountant_access_denied('', %w[new add_new edit update destroy], 'manage_phonebook') }

  def list
    @page_title = _('PhoneBook')
    @page_icon = 'book.png'
    @help_link = WIKI_HELP_LINK
    current_user.id = current_user.correct_id
    @phonebooks = Phonebook.user_phonebooks(current_user)
  end

  def add_new
    current_user.id = current_user.correct_id
    @phonebook.assign_attributes(added: Time.now, user: current_user)

    if @phonebook.valid? && @phonebook.save
      flash[:status] = _('record_successfully_added')
      redirect_to(action: :list)
    else
      flash_errors_for(_('Please_fill_all_fields'), @phonebook)
      redirect_to(action: :list, phonebook: params[:phonebook])
    end
  end

  def edit
    @page_title = _('Edit_PhoneBook')
    @page_icon = 'edit.png'
    @help_link = WIKI_HELP_LINK
  end

  def update
    if @phonebook.update(params[:phonebook])
      flash[:status] = _('record_successfully_updated')
      redirect_to(action: :list)
    else
      flash_errors_for(_('Record_was_not_saved'), @phonebook)
      redirect_to(action: :edit, id: @phonebook)
    end
  end

  def destroy
    @phonebook.destroy
    flash[:status] = _('record_successfully_deleted')
    redirect_to(action: :list)
  end

  private

  def find_phonebook
    @phonebook = Phonebook.where(id: params[:id], user_id: corrected_user_id).first

    unless @phonebook
      flash[:notice] = _('Record_was_not_found')
      redirect_to(action: :list) && (return false)
    end
  end

  def new_phonebook
    @phonebook = Phonebook.new(params[:phonebook])
  end

  def check_pbx_addon
    unless pbx_active?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      redirect_to(:root) && (return false)
    end
  end
end
