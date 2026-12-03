# -*- encoding : utf-8 -*-
# Remote Replication Database (the replication source of this server's MySQL).
# MySQL 8.4 renamed `SHOW SLAVE STATUS` to `SHOW REPLICA STATUS` and its Master_*/Slave_* columns to
# Source_*/Replica_*. The old model also queried at class load; now the connection is set up on first use.
class ReplicationRemote < ActiveRecord::Base
  self.abstract_class = true

  # nil when this server is not a replica, or the DB user may not read replica status
  # (needs REPLICATION CLIENT; the local Docker user does not have it)
  def self.local_status
    ActiveRecord::Base.connection.select_all('SHOW REPLICA STATUS').first
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.debug { "[replication] status not readable: #{e.message}" }
    nil
  end

  # 1 = both replication threads run on the source, 2 = not, 0 = no replication
  def self.db_replication_status
    unless @connected
      s = local_status || {}
      establish_connection(adapter: 'mysql2', host: s['Source_Host'].to_s, port: s['Source_Port'].to_i,
                           username: s['Source_User'].to_s, password: s['Source_User'].to_s, database: 'mor')
      @connected = true
    end
    db_replication = connection.select_all('SHOW REPLICA STATUS').first
    if db_replication.present?
      (db_replication['Replica_IO_Running'] == 'Yes') && (db_replication['Replica_SQL_Running'] == 'Yes') ? 1 : 2
    else
      0
    end
  end
end
