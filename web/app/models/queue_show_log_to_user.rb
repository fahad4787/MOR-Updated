# Simple Users assigned to Queue for reviewing logs
class QueueShowLogToUser < ActiveRecord::Base
  attr_protected

  belongs_to :user
  belongs_to :ast_queue, foreign_key: 'queue_id'
end
