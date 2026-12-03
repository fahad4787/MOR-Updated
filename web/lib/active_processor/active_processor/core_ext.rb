# -*- encoding : utf-8 -*-
# The old file redefined Hash#deep_merge, #deep_merge!, #deep_stringify_keys, #except and #except!.
# Ruby 3.3 and ActiveSupport 7.2 provide all of them, and the old copies broke Rails 7.2 startup
# (Hash#except without ActiveSupport's behaviour). Nothing else is needed here.
