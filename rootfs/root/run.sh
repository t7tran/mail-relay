#! /usr/bin/env bash
set -e # exit on error

# Variables
if [ -z "$SMTP_LOGIN" -o -z "$SMTP_PASSWORD" ] ; then
	echo "SMTP_LOGIN and SMTP_PASSWORD _must_ be defined"
	exit 1
fi

echo $RELAY_HOST_NAME > /etc/mailname

# STARTTLS for clients. Postfix offers it whenever the security level isn't "none", and then fails
# every handshake ("454 TLS not available due to local problem") if it can't read the certificate,
# the key, or a CA file it's given. The CA file only verifies client certificates, which the relay
# never asks for, so a missing one is dropped; a missing certificate is left to fail, loudly
if [ "${SERVER_SEC_LEVEL:-none}" != "none" ]; then
	for f in "$SERVER_CERT_FILE" "$SERVER_KEY_FILE"; do
		if [ ! -r "$f" ]; then
			echo "WARNING: SERVER_SEC_LEVEL=$SERVER_SEC_LEVEL but '$f' can't be read: STARTTLS will be offered and fail" >&2
		fi
	done
fi
if [ -n "$SERVER_CA_FILE" ] && [ ! -r "$SERVER_CA_FILE" ]; then
	echo "WARNING: SERVER_CA_FILE '$SERVER_CA_FILE' can't be read, so it isn't used" >&2
	export SERVER_CA_FILE=
fi

# Templates

compile() {
    if [[ -n "$1" ]]; then
		filePath=${1#*:}
		if [[ "$filePath" == *.template ]]; then
			gomplate -f "$filePath" > ${filePath%.template}
			filePath=${filePath%.template}
		fi
		[[ -f "${filePath}" && "$filePath" == *map ]] && postmap -o "${filePath}"
	fi
}

for f in $RECIPIENT_CANONICAL_MAPS $SENDER_BCC_MAPS $HEADER_CHECKS $SMTP_HEADER_CHECKS $CUSTOM_TRANSPORT_MAPS $BODY_CHECKS; do
    compile "$f"
done
for i in {1..10}; do
	var=CUSTOM_TRANSPORT_${i}_HEADER_CHECKS
    compile "${!var}"
done

gomplate -f /root/conf/postfix-main.cf > /etc/postfix/main.cf
gomplate -f /root/conf/postfix-master.cf > /etc/postfix/master.cf
gomplate -f /root/conf/sasl_passwd > /etc/postfix/sasl_passwd
postmap lmdb:/etc/postfix/sasl_passwd
# /etc/sasldb2
echo ${SMTPD_PASSWORD:-s0meP4s5} | saslpasswd2 -c -p -u ${RELAY_HOST_NAME} ${SMTPD_LOGIN:-sender}
postalias /etc/postfix/aliases

# Launch
rm -f /var/spool/postfix/pid/*.pid
exec /usr/bin/supervisord -n -c /etc/supervisord.conf
