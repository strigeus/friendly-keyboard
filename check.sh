#!/bin/zsh
# Builds the app and runs the tests. Nothing is typed into other apps.
#   ./check.sh         everything, and a search for private information; takes about a minute
#   ./check.sh --ci    only what works on GitHub's computers
cd "${0:A:h}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; bad() { echo "✗ $1"; fail=1; }

if [[ $1 != --ci ]]; then
    # Your user name, Git name and email, and any words of your own in .private-words (one per line; never uploaded).
    {
        whoami; git config --global user.name; git config --global user.email
        [[ -f .private-words ]] && cat .private-words
        echo "/Users/"
    } | awk 'length > 2' > "$T/words"
    git ls-files -co --exclude-standard | grep -v '^check.sh$' | tr '\n' '\0' | xargs -0 grep -niIF -f "$T/words" > "$T/private"
    if [[ -s $T/private ]]; then bad "possible private information:"; cut -c1-160 "$T/private"; else echo "✓ no private information found"; fi
    # Entries that are not uploaded yet
    new=$(git log --format='%ae %ce' @{u}..HEAD 2>/dev/null | tr ' ' '\n' | grep -v '@users.noreply.github.com$' | sort -u)
    [[ -n $new ]] && bad "an entry that is not uploaded yet shows an email address"
fi

./build.sh > "$T/build" 2>&1 || { grep "error:" "$T/build" || tail -20 "$T/build"; bad "it does not build"; exit 1; }
echo "✓ builds"
B="build/Friendly Keyboard.app/Contents/MacOS/FriendlyKeyboard"
run() { n=$1; shift; perl -e 'alarm 150; exec @ARGV' "$B" "$@" > "$T/$n" 2>&1; echo $? > "$T/$n.exit"; }
run standard --selftest &
run "one line" --selftest -twoLines NO &
run "title bar and function keys" --selftest -compactTitle NO -showFunctionKeys YES &
run "American" --selftest -keyShape ansi -editingKeys NO &
# This one opens real windows. They are not drawn, but it still waits until nobody has used the Mac for three minutes.
idle=$(( $(ioreg -c IOHIDSystem | awk '/HIDIdleTime/{print $NF; exit}') / 1000000000 ))
live=0; [[ $1 != --ci ]] && (( idle > 180 )) && live=1
[[ $live == 1 ]] && run "windows and menus" --lifecycle -autoHide YES -hoverOpen YES &
wait
for f in "$T"/*.exit; do
    n=${${f:t}%.exit}
    if [[ $(<"$f") == 0 ]] && ! grep -q "^FAIL" "$T/$n"; then echo "✓ $n"; grep "^skip" "$T/$n"; else bad "$n"; grep "FAIL" "$T/$n" || tail -5 "$T/$n"; fi
done
if [[ $1 != --ci ]]; then
    run "speed" --stress; grep -q "same answers" "$T/speed" && echo "✓ $(grep 'main thread wait' "$T/speed")" || bad "speed"
fi
[[ $1 != --ci && $live == 0 ]] && echo "- windows and menus: NOT tested, because the Mac is in use. Run this again when it is not."
[[ $fail == 0 ]] && echo "All good." || echo "Something needs attention."
exit $fail
