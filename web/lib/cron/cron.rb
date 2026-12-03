module Cron
  class << self
    def do_jobs
      cron_actions = %w[agg_export_cron]
      cron_actions.each do |action|
        Cron.send(action) do |job|
          # Do job of certain cron
          job.do_job
          # After job done, set new next_run_at
          job.next_run_at
        end
      end
    end

    def agg_export_cron
      agg_exports = AutoAggregateExport.where('next_run_at <= ? AND completed = 0', Time.now.to_fs(:db)).all
      agg_exports.each do |cron|
        job = AggregateExportJob.new(agg_export: cron)
        yield job
      end
    end
  end
end