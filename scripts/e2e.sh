#!/bin/zsh
# Drives a running build through its command line tool and checks the files it writes.
# Usage: scripts/e2e.sh [path/to/Foo.app]
#
# Needs the Screen Recording permission, "cli.enabled" and a token in FOO_TOKEN that allows everything.
# With the Accessibility permission, it presses the buttons of questions as well.
# Only a test window of its own is captured.

set -u
root=${0:A:h}/..
app=${1:-$root/build/Build/Products/Debug/Foo.app}
foo=${app:A}/Contents/Helpers/foo
dir=$(mktemp -d -t foo-e2e)
typeset -i passed=0 failed=0
typeset -A saved
typeset -a windows

cleanup() {
    for pid in $windows; do kill $pid 2>/dev/null; done
    for key value in ${(kv)saved}; do $foo config set $key $value >/dev/null; done
    rm -rf $dir
}
trap cleanup EXIT
trap 'exit 130' INT TERM

pass() { passed+=1; print -r -- "  ok    $1" }
fail() { failed+=1; print -r -- "  FAIL  $1: $2" }

# is NAME ACTUAL EXPECTED
is() { [[ $2 == $3 ]] && pass $1 || fail $1 "got '$2', expected '$3'" }
# has NAME TEXT PART
has() { [[ $2 == *$3* ]] && pass $1 || fail $1 "'$3' not found in '${2:0:200}'" }
# near NAME ACTUAL EXPECTED TOLERANCE
near() { (( abs(${2:-0} - $3) <= $4 )) && pass $1 || fail $1 "got '$2', expected $3 ± $4" }
# exits NAME STATUS COMMAND...
exits() {
    local name=$1 expected=$2; shift 2
    "$@" >/dev/null 2>&1
    is $name $? $expected
}
zmodload zsh/mathfunc

# Opens the test window and sets $window to its number.
open_window() {
    : > $dir/window
    $dir/target "$@" > $dir/window &
    windows+=($!)
    for _ in {1..50}; do [[ -s $dir/window ]] && break; sleep 0.1; done
    window=$(<$dir/window)
    [[ -n $window ]] || { print -u2 "The test window did not open."; exit 1 }
}
# Sets $width $height $seconds $frames $audio.
inspect() {
    width=0 height=0 seconds=0 frames=0 audio=0
    [[ -s $1 ]] && read -r width height seconds frames audio <<< "$($dir/media $1)"
}

print "Preparing"
swiftc -o $dir/target $root/scripts/e2e/target.swift & compiling=$!
swiftc -o $dir/panels $root/scripts/e2e/panels.swift & compiling_panels=$!
swiftc -o $dir/press $root/scripts/e2e/press.swift & compiling_press=$!
swiftc -o $dir/front $root/scripts/e2e/front.swift & compiling_front=$!
swiftc -o $dir/media $root/scripts/e2e/media.swift || exit 1
wait $compiling || exit 1
wait $compiling_panels || exit 1
wait $compiling_press || exit 1
wait $compiling_front || exit 1
state=$($foo status --json)
case $? in
    0) ;;
    6) print -u2 "The token in FOO_TOKEN is not valid."; exit 6 ;;
    *) print -u2 "Foo does not answer. Start it and allow the command line tool."; exit 1 ;;
esac
# The cleanup needs it as well, so this comes before anything is changed.
for scope in capture record ocr list ui search open history export config.get config.set plugins; do
    [[ $(print -r -- $state | plutil -extract access json -o - -) == *\"$scope\"* ]] || {
        print -u2 "FOO_TOKEN must contain a token of this build that allows everything, but “$scope” is missing."
        print -u2 "Create one in Settings › Command Line."
        exit 6
    }
done
[[ $(print -r -- $state | plutil -extract permissions.screenRecording raw -) == true ]] || {
    print -u2 "Foo has no Screen Recording permission."; exit 4
}
scale=$($foo list displays --json | plutil -extract 0.scale raw -)
saved[recording.countdown]=$($foo config get recording.countdown)
$foo config set recording.countdown 0

print "Arguments and settings"
exits "unknown command" 64 $foo nonsense
exits "bad rectangle" 64 $foo capture area --rect 1,2
exits "stop without a recording" 1 $foo record stop
exits "missing window" 64 $foo capture window --window 999999999 -o $dir/none.png
exits "missing file" 64 $foo ocr $dir/none.png
exits "unknown setting" 64 $foo config set no.such.setting 1
exits "bad value" 64 $foo config set gif.fps abc
saved[gif.fps]=$($foo config get gif.fps)
$foo config set gif.fps 12
is "setting is stored" "$($foo config get gif.fps)" 12
$foo config set gif.fps $saved[gif.fps]

print "Access"
bare=(env -u FOO_TOKEN $foo)
wrong=(env FOO_TOKEN=foo_wrong $foo)
allowed=" $($bare status --json | plutil -extract access json -o - - | tr -d '[]\"' | tr , ' ') "
exits "status needs no token" 0 $bare status
if [[ $allowed != *" capture "* ]]; then
    exits "screenshot without a token" 6 $bare capture screen -o $dir/denied.png
    is "nothing is captured" "$(ls $dir/denied.png 2>/dev/null)" ""
    is "hidden in the help" "$($bare -h | grep -c '^  capture ')" 0
fi
[[ $allowed == *" ui "* ]] && exits "question without a token" 1 $bare ui alert "e2e" --timeout 1
is "help with the token" "$($foo -h | grep -c '^  capture ')" 1
has "help of a hidden command" "$($bare capture -h)" "--rect"
is "completions are complete" "$($bare --generate-completion-script fish | grep -c 'capture')" \
    "$($foo --generate-completion-script fish | grep -c 'capture')"
# An invalid token is not the same as none.
exits "wrong token" 6 $wrong ui alert "e2e" --timeout 1
exits "wrong token for status" 6 $wrong status

print "AI models"
[[ $allowed != *" ai "* ]] && exits "model without a token" 6 $bare ai ask "e2e"
# Only the user can add the server and allow it.
if $foo ai models 2>/dev/null | grep -q ' e2e/test '; then
    bun $root/sidecar/test/server.ts 28711 $dir/server.log & windows+=($!)
    for _ in {1..50}; do nc -z 127.0.0.1 28711 2>/dev/null && break; sleep 0.1; done
    ask=($foo ai ask --model e2e/test)
    is "answers" "$($ask 你好)" "user: 你好 (0 images)"
    is "file from standard input" "$(print -n text | $ask 你好 --file -)" $'user: <input>\ntext\n</input>|你好 (0 images)'
    is "whole message" "$($ask 你好 --json | plutil -extract usage.output raw -)" 5
    # The start is enough to recognize the format.
    print -n '\x89PNG' > $dir/image
    exits "image for a model without eyes" 64 $ask 你好 --file $dir/image
    exits "unknown model" 64 $foo ai ask 你好 --model e2e/none
    exits "wrong name of a model" 64 $foo ai ask 你好 --model none
    exits "time limit" 1 $ask slow --timeout 1
    $ask slow >/dev/null & asking=$!
    # A background job of a script ignores SIGINT.
    sleep 1; : > $dir/server.log; kill -TERM $asking; sleep 1
    is "ends the request with the caller" "$(<$dir/server.log)" closed
    tools='"tools":[{"name":"weather","description":"","parameters":{"type":"object","properties":{}}}]'
    user='{"role":"user","content":"Cold?"}'
    events=$(print -r -- '{"model":"e2e/test","context":{"messages":['$user'],'$tools'}}' | $foo ai stream)
    has "tool call" $events '"id":"call_1","name":"weather"'
    message=$(print -r -- $events | tail -1 | plutil -extract message json -o - -)
    result='{"role":"toolResult","toolCallId":"call_1","toolName":"weather","content":"-3"}'
    events=$(print -r -- '{"model":"e2e/test","context":{"messages":['$user,$message,$result'],'$tools'}}' | $foo ai stream)
    has "answer to the result of a tool" $events "tool: "
    print -r -- '{"model":"e2e/test","context":{"messages":['$user']},"options":{"headers":{}}}' > $dir/request.json
    exits "option that is not allowed" 64 sh -c "$foo ai stream < $dir/request.json"
else
    print "  skipped: in Settings › AI, add the server “e2e” (http://127.0.0.1:28711/v1, model “test”)," \
        "and allow “ai” for this token"
fi

print "Plugins"
example=$root/examples/plugins/counter
has "guide needs no token" "$($bare plugin guide)" FOO_PLUGIN_SECRET
[[ $allowed != *" plugins "* ]] && exits "installing without a token" 6 $bare plugin install $example
exits "folder without a plugin" 64 $foo plugin install $dir
exits "restart of an unknown plugin" 64 $foo plugin restart no.such.plugin
# Only the user can turn it on and allow it.
if $foo plugin status | grep -q '^counter  *running' && $foo plugin list | grep -q '^counter '; then
    exits "installing again" 0 $foo plugin install $example
    has "lists the arguments" "$($foo plugin list)" "by  integer"
    is "arguments as JSON" "$($foo plugin list --json | tr -d ' \n' | grep -c '"default":1,.*"name":"by"')" 1
    count=$($foo plugin call counter get | plutil -extract count raw -)
    is "calls a plugin" "$($foo plugin call counter add '{"by": 2}' | plutil -extract count raw -)" $((count + 2))
    is "arguments from standard input" \
        "$(print '{"by": -2}' | $foo plugin call counter add - | plutil -extract count raw -)" $count
    exits "arguments that the plugin refuses" 64 $foo plugin call counter add '{"by": "a"}'
    exits "unknown interface" 64 $foo plugin call counter nonsense
    exits "window of an unknown plugin" 6 $bare plugin open no.such.plugin
    exits "restart" 0 $foo plugin restart counter
    is "keeps its data" "$($foo plugin call counter get | plutil -extract count raw -)" $count
    has "log" "$($foo plugin log counter --lines 1)" "Listening on"
else
    print "  skipped the example: install $example, turn it on and allow it for this token"
fi

print "Search"
has "finds an app" "$($foo search textedit)" "/System/Applications/TextEdit.app"
has "finds a command" "$($foo search capture.area)" "capture.area"
is "limit" "$($foo search a --limit 2 | wc -l | tr -d ' ')" 2
exits "nothing found" 1 $foo search zzqxzzqx
if ! pgrep -x Chess >/dev/null; then
    $foo search chess --open >/dev/null
    for _ in {1..50}; do pgrep -x Chess >/dev/null && break; sleep 0.1; done
    exits "opens an app" 0 pgrep -x Chess
    pkill -x Chess
fi

print "Questions"
app_pid=$(print -r -- $state | plutil -extract processID raw -)
# Waits until this many questions are on screen and prints how many there are.
panels() {
    local count
    for _ in {1..30}; do
        count=$($dir/panels $app_pid)
        [[ $count == $1 ]] && break
        sleep 0.1
    done
    print $count
}
# Runs in the background. Sets $asking.
ask() {
    $foo ui "$@" >/dev/null 2>&1 &
    asking=$!
    windows+=($asking)
}
exits "no choices" 64 $foo ui choose "e2e" < /dev/null
exits "unknown selected choice" 64 $foo ui choose "e2e" a b --selected c
exits "same button twice" 64 $foo ui confirm "e2e" --button a --button a
exits "no answer in time" 1 $foo ui confirm "e2e" --timeout 1
is "closes after the timeout" "$(panels 0)" 0
ask alert "e2e first"; first=$asking
is "appears" "$(panels 1)" 1
exits "waiting for its turn counts" 1 $foo ui input "e2e second" --timeout 1
is "the first one stays" "$(panels 1)" 1
print "one\ntwo" | $foo ui choose "e2e third" >/dev/null 2>&1 & third=$!
windows+=($third)
sleep 0.5
is "one at a time" "$(panels 1)" 1
kill $first
sleep 0.5
is "the next one follows" "$(panels 1)" 1
kill $third
is "closes when the caller is gone" "$(panels 0)" 0
# Asks for a confirmation, presses a button and prints the answer with the exit status.
confirm() {
    local button=$1 asking code; shift
    $foo ui confirm "e2e" --cancel-button e2e-no --timeout 10 "$@" >$dir/answer 2>/dev/null & asking=$!
    $dir/press $app_pid $button
    wait $asking; code=$?
    print "$(<$dir/answer) $code"
}
$dir/press
if (( $? != 2 )); then
    is "prints the only button" "$(confirm e2e-yes --button e2e-yes)" "e2e-yes 0"
    is "prints one of several buttons" "$(confirm e2e-b --button e2e-a --button e2e-b)" "e2e-b 0"
    is "prints nothing when cancelled" "$(confirm e2e-no)" " 3"
else
    print "  skipped the buttons: allow the terminal in System Settings › Privacy & Security › Accessibility"
fi

print "Screenshots"
open_window 60 120 500 400 30
has "window is listed" "$($foo list windows)" $window
output=$($foo capture window --window $window --no-shadow -o $dir/window.png)
is "prints the path" $output $dir/window.png
inspect $dir/window.png
is "window size" "$width×$height" "$((int(500 * scale)))×$((int(400 * scale)))"
$foo capture area --rect 100,180,300,200 -o $dir/area.heic >/dev/null
inspect $dir/area.heic
is "area size" "$width×$height" "$((int(300 * scale)))×$((int(200 * scale)))"
has "heic format" "$(file -b $dir/area.heic)" "HEIF"
$foo capture window --window $window --format jpeg -o - > $dir/pipe.jpg
has "jpeg to standard output" "$(file -b $dir/pipe.jpg)" "JPEG"
text=$($foo ocr $dir/window.png)
has "recognizes English" $text "Hello Foo"
has "recognizes Chinese" $text "你好世界"
has "recognizes standard input" "$($foo ocr - < $dir/window.png)" "Row 3"
has "history" "$($foo history --limit 5)" $dir/area.heic

print "Recordings"
open_window 600 120 400 300 30 animate
$foo record start window --window $window --system-audio -o $dir/video.mov >/dev/null
has "status while recording" "$($foo record status)" "recording"
exits "second recording" 1 $foo record start screen
sleep 2
$foo record pause
sleep 2
$foo record resume
sleep 2
output=$($foo record stop)
is "prints the path of the recording" $output $dir/video.mov
inspect $dir/video.mov
is "video size" "$width×$height" "$((int(400 * scale)))×$((int(300 * scale)))"
near "pause is left out" $seconds 4 0.8
is "system audio" $audio 1
$foo record start area --rect 620,180,200,100 --no-system-audio --duration 2 -o $dir/area.mp4 >/dev/null
inspect $dir/area.mp4
near "fixed duration" $seconds 2 0.4
is "no audio" $audio 0
$foo export $dir/video.mov $dir/clip.gif --from 1 --to 2 --fps 10 --width 200 >/dev/null
inspect $dir/clip.gif
is "GIF size" "$width×$height" "200×150"
near "GIF frames" $frames 10 1
near "GIF duration" $seconds 1 0.15
$foo export $dir/video.mov $dir/clip.mp4 --from 1 --to 2.5 >/dev/null
inspect $dir/clip.mp4
near "trimmed duration" $seconds 1.5 0.15

# Last, because the window stays open and would cover the others.
if $foo plugin list | grep -q '^counter  *-  '; then
    print "Plugin window"
    exits "opens" 0 $foo plugin open counter
    sleep 1
    # Its page stops while the window is covered by another app.
    is "in front of other apps" "$($dir/front $app_pid)" $app_pid
    exits "opens again" 0 $foo plugin open counter
    # Foo leaves out its own windows, but not those of plugins.
    line=$($foo list windows | grep -m1 计数器)
    frame=$(print -r -- $line | grep -oE -m1 -- '-?[0-9]+,-?[0-9]+,[0-9]+,[0-9]+')
    $foo capture window --window ${line%% *} -o $dir/plugin.png >/dev/null
    has "screenshot of the window" "$($foo ocr $dir/plugin.png)" 计数器
    $foo capture area --rect $frame -o $dir/plugin-area.png >/dev/null
    has "screenshot of the area" "$($foo ocr $dir/plugin-area.png)" 计数器
    $foo record start area --rect $frame --no-system-audio --duration 1 -o $dir/plugin.mp4 >/dev/null
    $foo export $dir/plugin.mp4 $dir/plugin.gif --fps 5 >/dev/null
    # The few colors of a GIF make the last character hard to read.
    has "recording of the area" "$($foo ocr $dir/plugin.gif)" 计数
fi

print
print "$passed passed, $failed failed"
(( failed == 0 ))
