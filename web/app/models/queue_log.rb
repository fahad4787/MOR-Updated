# -*- encoding : utf-8 -*-
class QueueLog < ActiveRecord::Base
  self.table_name = :queue_log
  attr_accessible :id, :time, :queuename, :agent, :event, :data1, :data2, :data3, :data4, :data5, :callid

  def self.filter(options, session_from, session_till)
    queuename, agent, event = options[:s_queuename], options[:s_agent], options[:s_event]
    data1, data2, data3, data4, data5, callid = options[:s_data1], options[:s_data2], options[:s_data3], options[:s_data4], options[:s_data5], options[:s_callid]
    current_user = options[:current_user]
    current_user_id = current_user.id

    where = []
    where << "queuename LIKE #{ActiveRecord::Base::sanitize(queuename)}" if queuename.present?
    where << "agent LIKE #{ActiveRecord::Base::sanitize(agent)}" if agent.present?
    where << "event LIKE #{ActiveRecord::Base::sanitize(event)}" if event.present?
    where << "data1 LIKE #{ActiveRecord::Base::sanitize(data1)}" if data1.present?
    where << "data2 LIKE #{ActiveRecord::Base::sanitize(data2)}" if data2.present?
    where << "data3 LIKE #{ActiveRecord::Base::sanitize(data3)}" if data3.present?
    where << "data4 LIKE #{ActiveRecord::Base::sanitize(data4)}" if data4.present?
    where << "data5 LIKE #{ActiveRecord::Base::sanitize(data5)}" if data5.present?
    where << "callid LIKE #{ActiveRecord::Base::sanitize(callid)}" if callid.present?
    where << "STR_TO_DATE(LEFT(time, 19), '%Y-%m-%d %H:%i:%S') >= '#{session_from}'"
    where << "STR_TO_DATE(LEFT(time, 19), '%Y-%m-%d %H:%i:%S') <= '#{session_till}'"

    queue_log = QueueLog.select("*, STR_TO_DATE(LEFT(time, 19), '%Y-%m-%d %H:%i:%S') AS converted_time").where(where.join(' AND '))

    if current_user.is_reseller?
      queue_names = AstQueue.distinct.where(owner_id: current_user_id).pluck(:name)
      queue_log = queue_log.where(queuename: queue_names)
    elsif current_user.is_user?
      queue_ids = QueueShowLogToUser.distinct.where(user_id: current_user_id).pluck(:queue_id)
      queue_names = AstQueue.distinct.where(id: queue_ids).pluck(:name)
      queue_log = queue_log.where(queuename: queue_names)
    end

    queue_log
  end

  def self.order_by(options, fpage, items_per_page)
    order_by, order_desc = options[:order_by], options[:order_desc]
    order_string = ''

    if order_by.present? && order_desc.present?
      order_string << "#{order_by} #{order_desc.to_i.zero? ? 'ASC' : 'DESC'}" if QueueLog.accessible_attributes.member?(order_by)
    end

    QueueLog.order(order_string).limit("#{fpage}, #{items_per_page}").all
  end
end
