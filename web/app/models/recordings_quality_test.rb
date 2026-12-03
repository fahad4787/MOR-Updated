# -*- encoding : utf-8 -*-
# Send recorded calls to managers for quality inspection
class RecordingsQualityTest < ActiveRecord::Base
  attr_protected

  belongs_to :destinationgroup, foreign_key: 'destination_group_id'

  validates :email,
            format: {with: /\A([^@\s]+)@((?:[-a-z0-9]+\.)+[a-z]{2,})\Z/i, message: _('invalid_email') }
  validates :calls_quantity,
            numericality: {greater_than: 0, only_integer: true, message: _('Quality_Test_Calls_Quantity_must_be_a_positive_integer')}

  def find_matching_recordings
    Recording.where('datetime >= ? AND destination_group_id = ?', created_at, destination_group_id).order(:datetime).limit(calls_quantity)
  end

  def email_body
    body = "Recordings Quality Test for Destination Group - #{destinationgroup.try(:name)}:<br/><br/><ol>"

    external_recordings_server = Confline.get_value('Recordings_addon_IP').to_s

    find_matching_recordings.each_with_index do |recording|
      if recording.check_if_file_exist
        body << "<li><a href='#{Web_URL}#{Web_Dir}/recordings/#{recording.uniqueid}.mp3'>#{recording.uniqueid}</a></li>"
      elsif recording.local == 0 && external_recordings_server.present?
        body << "<li><a href='http://#{external_recordings_server}/recordings/#{recording.uniqueid}.mp3'>#{recording.uniqueid}</a></li>"
      end
    end

    body << '</ol>'
    body.html_safe
  end
end
