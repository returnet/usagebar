#!/bin/bash
# A stdio app-server. Assert the real request sequence and EOF handshake.
[[ "$1" == app-server && "$PWD" == "$HOME" ]] || exit 40
IFS= read -r init && [[ "$init" == *'"method":"initialize"'* ]] || exit 41
IFS= read -r ready && [[ "$ready" == *'"method":"initialized"'* ]] || exit 41
IFS= read -r request && [[ "$request" == *'"id":2'* && "$request" == *'"method":"account/rateLimits/read"'* ]] || exit 41
mode=$(cat "$HOME/mode")
case "$mode" in
    delayed)
        # A closed pipe is readable at EOF. An open, idle pipe stays unreadable.
        /usr/bin/perl -MIO::Select -e 'exit(IO::Select->new(\*STDIN)->can_read(9) ? 43 : 0)' || exit 43
        ;;
    hang)
        printf '%s\n' "$mode" > "$HOME/hang-started" || exit 45
        exec /bin/sleep 15
        ;;
    empty) exit 0 ;;
esac
printf '%s\n' '{"method":"notice","params":{"id":2}}' '{"id":"2","result":{"wrong":true}}'
reply=$(cat "$HOME/reply")
case "$mode" in
    partial) printf '%s' "$reply"; exit 0 ;;
    error) printf '%s\n' '{"id":2,"error":{"code":-1,"message":"unavailable"}}' ;;
    *) printf '%s\n' "$reply" ;;
esac
# Leave stdout open until the client acknowledges the matching envelope with EOF.
IFS= read -r unused && exit 44
printf '%s\n' "$mode" > "$HOME/closed"
[[ "$mode" != nonzero ]] || exit 42
exit 0
