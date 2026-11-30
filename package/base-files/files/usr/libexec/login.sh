#!/bin/sh

[ -t 0 ] && {
	tty_dev=$(readlink /proc/self/fd/0)
	case "$tty_dev" in
		/dev/console|/dev/tty[0-9]*)
			export TERM=${TERM:-linux}
			;;
		/dev/*)
			export TERM=vt102
			;;
	esac
}

# Batman #255: a password-less root shell only when ttylogin is explicitly 0; unreadable / missing / anything
# else asks for the password (rom root is "!", so nobody gets in until an owner sets one).
[ "$(uci -q get system.@system[0].ttylogin)" = 0 ] && exec /bin/login -f root

exec /bin/login
