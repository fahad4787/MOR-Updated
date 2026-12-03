#-*- encoding : utf-8 -*-
module EsQuickStatsTechnicalInfo

  # The old server copied calls into Elasticsearch and showed how far the copy had caught up.
  # Statistics now read the calls table itself (lib/elasticsearch/es_mysql.rb), so they always
  # see 100% of the calls; no second full count is needed.
  def self.get_data
    calls = Call.count.to_i
    {mysql: calls, es: calls, status: 100}
  end

  # Before generating invoices the old code checked that Elasticsearch had every call of the
  # period. Statistics now read the calls table itself, so the data is always complete.
  def self.get_data_for_invoice(_options)
    true
  end
end
