#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "usage: $0 <launcher-log> <stub-log> <java-log>" >&2
    exit 2
fi

components=(launcher stub java)
suffixes=(/Droidmac /Droidmac/runtime /Droidmac/keybinds)
logs=("$1" "$2" "$3")
roots=()

for index in 0 1 2; do
    component=${components[$index]}
    log=${logs[$index]}
    [[ -r "$log" ]] || { echo "cannot read $component log: $log" >&2; exit 1; }
    matches=$(sed -nE "s/^.*\[paths\] component=${component} root=(\/.*)$/\1/p" "$log")
    count=$(printf '%s\n' "$matches" | awk 'NF { n++ } END { print n+0 }')
    [[ "$count" -eq 1 ]] || {
        echo "expected one [paths] line for $component in $log; found $count" >&2
        exit 1
    }
    path=$matches
    suffix=${suffixes[$index]}
    [[ "$path" == "$suffix" || "$path" == *"$suffix" ]] || {
        echo "$component path does not end in $suffix: $path" >&2
        exit 1
    }
    roots[$index]=${path%"$suffix"}
done

if [[ ${roots[0]} != "${roots[1]}" || ${roots[0]} != "${roots[2]}" ]]; then
    echo "Droidmac roots differ: launcher=${roots[0]} stub=${roots[1]} java=${roots[2]}" >&2
    exit 1
fi

echo "Droidmac path roots agree: ${roots[0]}/Droidmac"
