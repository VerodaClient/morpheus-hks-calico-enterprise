#!/bin/sh
# Connectivity checks for the demo app. Usage: sh demo/test.sh
t(){ printf "%-28s " "$1"; c=$(kubectl -n demo exec deploy/client -- curl -s -o /dev/null -m 6 -w "%{http_code}" "$2" 2>/dev/null); [ -n "$c" ] && [ "$c" != "000" ] && echo "ALLOWED ($c)" || echo "BLOCKED"; }
t "client -> frontend" http://frontend
t "client -> backend" http://backend
t "client -> support.hpe.com" https://support.hpe.com
t "client -> example.com" https://example.com
printf "%-28s " "frontend -> backend"; kubectl -n demo exec deploy/frontend -- wget -q -O /dev/null -T 6 http://backend 2>/dev/null && echo ALLOWED || echo BLOCKED
