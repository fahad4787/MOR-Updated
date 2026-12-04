# Rails 7 loads code with Zeitwerk, which expects one constant per file named after the file.
# The old app (Rails 4.1, classic autoloader) also kept some old bundled libraries in lib/ that
# load their own parts with `require`. Those are kept out of Zeitwerk and loaded on first use,
# the same way the old app did.

lib = Rails.root.join('lib')
# Old code requires some lib files by short name (`require 'money'`, `require 'templateXL/...'`)
[lib, lib.join('templateXL'), lib.join('templateXL/templateXL')].map(&:to_s).each do |dir|
  $LOAD_PATH.unshift(dir) unless $LOAD_PATH.include?(dir)
end

Rails.autoloaders.each do |loader|
  # File names whose constant does not follow Rails naming
  loader.inflector.inflect('api_client' => 'APIClient', 'kazoo_api' => 'KazooAPI', 'templateXL' => 'TemplateXL', 'sql_cache' => 'SQLCache',
                           'blocked_ip' => 'BlockedIP', 'dst_new_score' => 'Dst_new_score', 'src_new_score' => 'Src_new_score',
                           'dst_scoring' => 'Dst_scoring', 'src_scoring' => 'Src_scoring', 'aws' => 'AWS')
end

# Old bundled libraries: payment gateways (all switched off on the old server) and helpers.
# Not dead, so loaded on first use with Ruby's own autoload.
legacy_libs = {
  Money: 'money.rb',
  Cyberplat: 'cyberplat.rb',
  Linkpoint: 'linkpoint.rb',
  Paypal: 'paypal.rb',
  WebMoney: 'web_money.rb',
  OuroborosPayment: 'ouroboros/ouroboros_payment.rb'
}
# Files and folders that only the libraries above load, or that are obsolete in Ruby 3.3:
# - pop.rb, smtp_tls.rb: old copies/patches of Net::POP and Net::SMTP (now gems with TLS built in)
# - clickatell.rb: SMS library whose files were never shipped (lib/clickatell/ is missing)
# - ruby_extensions.rb: loads lib/extensions/, which is missing
# - extensions.rb: patches for the in_place_editor plugin, which the views no longer use
# - model_helpers.rb, matrix.rb: never used (no caller anywhere)
# - patches and scripts that are required by hand: pdf_gen/prawn.rb, templateXL/*_patch.rb, scripts/
# - not application code: tasks, assets, active_processor (payment gateways, ported later)
ignored = %w[money.rb money bank support core-ext cyberplat.rb cyberplat linkpoint.rb linkpoint
             paypal.rb paypal web_money.rb webmoney pop.rb smtp_tls.rb clickatell.rb ruby_extensions.rb extensions.rb model_helpers.rb matrix.rb
             ouroboros/ouroboros_payment.rb pdf_gen/prawn.rb pdf_gen/legacy_table.rb templateXL/templateXL/legacy_worksheet_patch.rb
             templateXL/templateXL/reference_patch.rb templateXL/templateXL/xlsx_parser_patch.rb
             scripts tasks assets active_processor]

Rails.autoloaders.main.ignore(*ignored.map { |f| lib.join(f) })
# Cron jobs called by hourly_actions (Cron.do_jobs): lib/cron/cron.rb is module Cron and the job
# classes are top-level (AggregateExportJob), as in the old app, so these folders add no namespace.
Rails.autoloaders.main.collapse(lib.join('cron'), lib.join('cron/cron_jobs'), lib.join('cron/cron_jobs/runs'))
legacy_libs.each { |const, file| Object.autoload(const, lib.join(file).to_s) }
