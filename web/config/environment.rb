require_relative 'application'

Encoding.default_internal = Encoding::UTF_8
Encoding.default_external = Encoding::UTF_8

Rails.application.initialize!

# Constants used all over the old code (values from the old server, except where noted)
ExceptionNotifier_exception_recipients = []
ExceptionNotifier_email_prefix = "[CLIENT] "
Default_Language = "en"
Debug_File = ENV.fetch('MOR_DEBUG_FILE', Rails.root.join('log', 'gui_debug.log').to_s)
Default_Context = "mor"
Actual_Dir = ENV.fetch('MOR_ACTUAL_DIR', Rails.root.to_s)
Web_Dir = ENV.fetch('MOR_WEB_DIR', '')          # old production used "/billing"
Web_URL = ENV.fetch('MOR_WEB_URL', 'http://localhost:3000')
Main_User_ID = 0
SERVER_ID = 1
F_BACKUPS = 0
