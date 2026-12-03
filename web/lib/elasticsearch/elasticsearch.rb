# -*- encoding : utf-8 -*-
module Elasticsearch
  # Call statistics used to come from a separate Elasticsearch 1.x server. They are now answered
  # from MySQL by EsMysql with the same request and answer format (see es_mysql.rb).
  def self.search_mor_calls(body = {}, options = {})
    EsMysql.search(body, options)
  end

  # All possible ES errors/malfunctions must be escaped here.
  #  if something went wrong, false must be returned.
  #  this method call must always be checked for false return.
  def self.safe_search_mor_calls(body = {}, options = {})
    begin
      response = self.search_mor_calls(body, options)
    rescue => e
      Rails.logger.error("[EsMysql] #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}")
      return false
    end

    if response.try(:[], 'error').present?
      return false
    end

    return response
  end

  # Nothing to copy any more: statistics read the calls table directly.
  def self.resync
  end

end
