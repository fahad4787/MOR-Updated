# The old code often saves form values (params) in the login session, e.g. to show a form again
# after an error. Since Rails 7.1 a params object also keeps a link to the whole web request, which
# cannot be saved: memcached then refused the WHOLE session for that page ("can't dump IO"), so
# messages and other session changes were lost. Save only the values and the permitted flag.
module LegacyParamsMarshal
  def marshal_dump
    [@parameters, @permitted]
  end

  def marshal_load(data)
    @parameters, @permitted = data
    @logging_context = {}
  end
end

ActionController::Parameters.prepend(LegacyParamsMarshal)
