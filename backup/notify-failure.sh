#!/usr/bin/env bash
#
# Pop a Windows toast saying a backup unit failed. Run by
# autofauna-backup-failed.service via OnFailure= in autofauna-backup.service.
# The desktop runs WSL, so a Linux notification would go nowhere; the toast
# lands in the Windows Action Center and stays there until dismissed.
#
# Usage: notify-failure.sh <unit name> [body text]

set -uo pipefail

UNIT="${1:-autofauna-backup}"
PS=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
TITLE="Autofauna backup failed"
BODY="${2:-journalctl --user -u $UNIT}"

echo "!! $UNIT failed; see: journalctl --user -u $UNIT" >&2

[[ -x "$PS" ]] || { echo "!! no powershell.exe; toast skipped" >&2; exit 0; }

# Built-in WinRT toast API, no modules needed. The app id is PowerShell's own,
# which Windows already knows, so the toast isn't silently dropped.
read -r -d '' SCRIPT <<EOF
\$ErrorActionPreference = 'Stop'
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
\$xml = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
\$text = \$xml.GetElementsByTagName('text')
\$text.Item(0).AppendChild(\$xml.CreateTextNode('$TITLE')) | Out-Null
\$text.Item(1).AppendChild(\$xml.CreateTextNode('$BODY')) | Out-Null
\$toast = [Windows.UI.Notifications.ToastNotification]::new(\$xml)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe').Show(\$toast)
EOF

# -EncodedCommand (UTF-16LE base64): powershell.exe ignores a script piped to
# "-Command -" when run through WSL interop.
"$PS" -NoProfile -NonInteractive -EncodedCommand "$(printf '%s' "$SCRIPT" | iconv -t UTF-16LE | base64 -w0)" \
  || echo "!! toast failed" >&2

# A failed toast must not make this unit fail too; the journal line above stands.
exit 0
