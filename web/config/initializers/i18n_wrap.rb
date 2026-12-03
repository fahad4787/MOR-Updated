# AS: development sees untranslated strings
# Plain lookups (no arguments) are cached per locale outside development: translations are fixed files
# loaded at boot, and big lists ask for the same words on every row.
MOR_TRANSLATION_CACHE = Concurrent::Map.new

def _(str, *args)
  if args.empty? && !Rails.env.development?
    cached = MOR_TRANSLATION_CACHE.fetch_or_store(I18n.locale) { Concurrent::Map.new }
               .compute_if_absent(str) { _uncached(str).freeze }
    return cached.dup
  end
  _uncached(str, *args)
end

def _uncached(str, *args)
  hash = {}
  unless args.blank?
    keys = [:s]
    args_size = args.size - 1
    args_size.times {|index| keys << "s#{index.next}".to_sym}
    hash = Hash[keys.zip(args)]
  end

  current_locale = I18n.locale.to_s
  begin
    hash[:raise] = true
    translation = Rails.env == 'development' ? I18n.t("mor.#{str}", **hash) : I18n.t("mor.#{str}", **hash, default: str)
  rescue I18n::MissingTranslationData
    I18n.locale = 'en'
    hash[:raise] = false
    translation = Rails.env == 'development' ? I18n.t("mor.#{str}", **hash) : I18n.t("mor.#{str}", **hash, default: str)
    I18n.locale = current_locale
  end

  return translation
end
