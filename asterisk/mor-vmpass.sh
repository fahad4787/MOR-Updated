#!/bin/bash
# Voicemail "externpass": Asterisk runs this when someone changes their voicemail PIN from the phone,
# with the arguments: context mailbox new-PIN. The engine saves the PIN to voicemail_boxes (as the old
# realtime voicemail did). Talks to the engine's FastAGI port (no curl or nc in the image).
[ $# -eq 3 ] || exit 1
exec 3<>/dev/tcp/engine/4573 || exit 1
printf 'agi_network: yes\nagi_network_script: vmpass\nagi_arg_1: %s\nagi_arg_2: %s\nagi_arg_3: %s\n\n' "$1" "$2" "$3" >&3
read -r -t 5 reply <&3
exec 3>&-
[ "$reply" = "OK" ]
