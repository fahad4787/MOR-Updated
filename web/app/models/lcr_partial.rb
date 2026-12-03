# -*- encoding : utf-8 -*-
# Call Log model
class LcrPartial < ActiveRecord::Base
  attr_accessible :id, :main_lcr_id, :prefix, :destinationgroup_id, :destination_name, :lcr_id, :user_id

  belongs_to :lcr
  belongs_to :main_lcr, class_name: 'Lcr'

  # finds if such partial allready exists
  def duplicate_partials
    sql = "SELECT COUNT(*) as 'count' FROM lcr_partials WHERE destination_name = '#{destination_name}'
      AND main_lcr_id = '#{main_lcr_id}' AND destinationgroup_id = '#{destinationgroup_id}'
      AND prefix = '#{prefix}' AND user_id = #{user_id}"
    dup_partials = ActiveRecord::Base.connection.select_one(sql)
    dup_partials['count'].to_i
  end

  # checks for lower partial (which prefix starts as our original partial)
  def lower_partials
    LcrPartial.find_by_sql("SELECT * FROM lcr_partials WHERE main_lcr_id = '#{main_lcr_id}'
      AND user_id = #{user_id} AND prefix LIKE '#{prefix}%' AND LENGTH(prefix) > LENGTH('#{prefix}')")
  end

  def self.clone_partials(lcr, original_lcr_id)
    query = "INSERT INTO lcr_partials (main_lcr_id, prefix, lcr_id, user_id)
             SELECT lcr_partials.main_lcr_id, lcr_partials.prefix, #{lcr.id}, #{lcr.user_id}
             FROM   lcr_partials
             WHERE  lcr_partials.lcr_id = #{original_lcr_id}"
    ActiveRecord::Base.connection.execute(query)
  end

  def update_by(params)
    self.main_lcr_id = params[:main_lcr]
    self.lcr_id = params[:lcr]
    self.prefix = params[:prefix]
  end

  def self.used_prefixes(lcr_id, user_id)
    LcrPartial.distinct(:prefix).where(main_lcr_id: lcr_id, user_id: user_id).where('LENGTH(prefix) > 0').pluck(:prefix)
  end

  def self.used_destination_groups(lcr_id, user_id)
    LcrPartial.distinct(:destinationgroup_id).where(main_lcr_id: lcr_id, user_id: user_id).where('destinationgroup_id >= 0').pluck(:destinationgroup_id)
  end

  def prefix_active_destinations
    lp_str = ''
    lower_partials.each { |lp| lp_str << " AND destinations.prefix NOT LIKE '#{lp.prefix}%'" }

    ActiveRecord::Base.connection.select_all(
      "
        SELECT destinations.* FROM destinations WHERE prefix = '#{prefix}'

        UNION

        SELECT destinations.*
        FROM destinations
        LEFT JOIN (
                   SELECT lcr_partials.id AS 'lcr_partial_id',
                          joined_destinations.prefix
                   FROM lcr_partials
                   JOIN lcrs ON lcrs.id = lcr_partials.lcr_id
                   JOIN destinations AS joined_destinations ON (
                                                     (
                                                      (LENGTH(joined_destinations.name) > 0)
                                                      AND (LENGTH(lcr_partials.destination_name) > 0)
                                                      AND (joined_destinations.name LIKE lcr_partials.destination_name)
                                                     )
                                                     OR (
                                                         (LENGTH(joined_destinations.prefix) > 0)
                                                         AND (LENGTH(lcr_partials.prefix) > 0)
                                                         AND (joined_destinations.prefix = lcr_partials.prefix)
                                                        )
                                                     OR (
                                                         joined_destinations.destinationgroup_id = lcr_partials.destinationgroup_id
                                                         AND lcr_partials.destinationgroup_id > 0
                                                        )
                                                    )
                   WHERE main_lcr_id = #{main_lcr_id}
                         AND lcr_partials.id != #{id}
                  ) AS X ON X.prefix = destinations.prefix
        WHERE destinations.prefix LIKE '#{prefix}%'
              AND X.lcr_partial_id IS NULL
              #{lp_str}
        ORDER BY prefix
        ;
      "
    )
  end
end
