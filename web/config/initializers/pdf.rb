# The old app loaded its PDF font from the prawn gem's own folder ("#{Prawn::BASEDIR}/data/fonts").
# prawn 2.x no longer ships DejaVuSans.ttf, so the same font file (copied from the old server's
# prawn 0.12.0) is kept in vendor/fonts. DejaVu fonts are free to use and redistribute.
MOR_PDF_FONT_DIR = Rails.root.join('vendor/fonts').to_s
MOR_PDF_FONT = File.join(MOR_PDF_FONT_DIR, 'DejaVuSans.ttf')

# Old-style PDF tables (prawn-layout); loaded after the prawn-table gem so it replaces pdf.table.
require 'prawn'
require 'prawn/table'
require Rails.root.join('lib/pdf_gen/legacy_table').to_s
