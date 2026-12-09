# Old code lists form errors with `object.errors.each { |key, value| ... }` (about 40 places, e.g. the
# shared `flash_errors_for`). Rails 4 passed the field and the message; Rails 7 passes one error object,
# so `value` was empty and failed forms showed "User was not created" with blank "*" lines.
# Blocks that take two values get (field, message) again; everything else works as in Rails 7.
module LegacyErrorsEach
  def each(&block)
    return super unless block && block.arity == 2

    @errors.each { |error| yield error.attribute, error.message }
  end
end

ActiveModel::Errors.prepend(LegacyErrorsEach)
