#-*- encoding : utf-8 -*-
module EsCallsResellers
  extend UniversalHelpers

  def self.get_data
    es_reseller_calls = Elasticsearch.safe_search_mor_calls(ElasticsearchQueries.reseller_calls)
    reseller_calls_data_prepare(es_reseller_calls) if es_reseller_calls
  end

  def self.reseller_calls_data_prepare(es_reseller_calls)
    resellers_id = User.where(usertype: 'reseller').pluck(:id)
    resellers = es_reseller_calls['aggregations']['agg_by_resellers']['buckets']
    data = []
    reseller_users = []
    data[0] = 0
    resellers_id.each do |reseller_id|
      data[reseller_id] = 0
      users_id = User.where(owner_id: reseller_id).pluck(:id)
      users_id.each do |user_id|
        reseller_users[user_id] = reseller_id.to_i
      end
    end

    resellers.each do |reseller|
      reseller_id = reseller['key'].to_i
      data[reseller_id] += reseller['doc_count']

      reseller['agg_by_dst_users']['buckets'].each do |user|
      	user_id = user['key'].to_i

      	if reseller_users[user_id].to_i != reseller_id
          data[reseller_users[user_id].to_i] += user['doc_count'] if data[reseller_users[user_id].to_i].present?
        end
      end
    end
    data
  end
end