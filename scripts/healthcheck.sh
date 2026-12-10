#!/bin/bash
# VoIP sunucusu saglik kontrolu
LOG=/var/log/voip-healthcheck.log
NOW=$(date '+%Y-%m-%d %H:%M:%S')

# 1. Asterisk servisi calisiyor mu?
if systemctl is-active --quiet asterisk; then
  echo "$NOW OK asterisk calisiyor" >> "$LOG"
else
  echo "$NOW HATA asterisk durmus, yeniden baslatiliyor" >> "$LOG"
  systemctl restart asterisk
fi

# 2. Disk doluluk orani
DISK=$(df / --output=pcent | tail -1 | tr -dc '0-9')
if [ "$DISK" -gt 80 ]; then
  echo "$NOW UYARI disk %$DISK dolu" >> "$LOG"
fi

# 3. Kayitli telefon sayisi
KAYITLI=$(asterisk -rx 'pjsip show contacts' 2>/dev/null | grep -c '/sip:')
echo "$NOW BILGI kayitli telefon sayisi: $KAYITLI" >> "$LOG"
