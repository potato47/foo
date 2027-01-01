#!/bin/zsh
# Drives a running build through its command line tool and checks the files it writes.
# Usage: scripts/e2e.sh [path/to/Foo.app]
#
# Needs the Screen Recording permission, and in Settings › Command Line everything turned on.
# Without "foo ai", the checks of AI models are left out.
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

# Never turned on, so nothing of it runs.
temporary=dev.semicoder.foo.e2e
cleanup() {
    [[ -d $dir/$temporary ]] && $foo plugin uninstall $temporary >/dev/null 2>&1
    for pid in $windows; do kill $pid 2>/dev/null; done
    for key value in ${(kv)saved}; do $foo app config set $key $value >/dev/null; done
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
state=$($foo app status --json)
(( $? == 0 )) || { print -u2 "Foo does not answer. Start it and allow the command line tool."; exit 1 }
open_modules=$(print -r -- $state | plutil -extract modules json -o - -)
# The cleanup needs it as well, so this comes before anything is changed.
for module in tool.screenshot tool.recording ui plugin app; do
    [[ $open_modules == *\"$module\"* ]] || {
        print -u2 "“foo ${module/./ }” is not open. Turn it on in Settings › Command Line."
        exit 6
    }
done
[[ $(print -r -- $state | plutil -extract permissions.screenRecording raw -) == true ]] || {
    print -u2 "Foo has no Screen Recording permission."; exit 4
}
scale=$($foo tool screenshot displays --json | plutil -extract 0.scale raw -)
saved[recording.countdown]=$($foo app config get recording.countdown)
$foo app config set recording.countdown 0

print "Arguments and settings"
exits "unknown command" 64 $foo nonsense
exits "bad rectangle" 64 $foo tool screenshot area --rect 1,2
exits "stop without a recording" 1 $foo tool recording stop
exits "missing window" 64 $foo tool screenshot window --window 999999999 -o $dir/none.png
exits "missing file" 64 $foo tool screenshot ocr $dir/none.png
exits "unknown setting" 64 $foo app config set no.such.setting 1
exits "bad value" 64 $foo app config set gif.fps abc
saved[gif.fps]=$($foo app config get gif.fps)
$foo app config set gif.fps 12
is "setting is stored" "$($foo app config get gif.fps)" 12
$foo app config set gif.fps $saved[gif.fps]

print "Access"
exits "cannot open the command line" 64 $foo app config set cli.enabled true
exits "cannot turn on AI models" 64 $foo app config set ai.enabled true
is "help lists the tools" "$($foo -h | grep -c '^  tool ')" 1
has "completions are complete" "$($foo --generate-completion-script fish)" "microphones"
exits "old name of a command" 64 $foo capture area

print "AI models"
# Only the user can add the server and allow it.
if [[ $open_modules != *\"ai\"* ]]; then
    exits "not open" 6 $foo ai ask "e2e"
elif $foo ai models 2>/dev/null | grep -q ' e2e/test '; then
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
    has "tokens from the cache" $events '"cacheRead":2'
    has "conversation that is too long" "$($ask 'too long' --json 2>/dev/null)" contextOverflow
    has "provider that is busy" "$($ask overloaded --json 2>/dev/null)" temporary
    has "levels of thinking" "$($foo ai models --json)" '"reasoning"'
    print -r -- '{"model":"e2e/test","context":{"messages":['$user']},"options":{"headers":{}}}' > $dir/request.json
    exits "option that is not allowed" 64 sh -c "$foo ai stream < $dir/request.json"
else
    print "  skipped: in Settings › AI, add the server “e2e” (http://127.0.0.1:28711/v1, model “test”)"
fi

print "Plugins"
example=$root/examples/plugins/counter
has "guide" "$($foo plugin guide)" "foo.ready()"
has "types" "$($foo plugin types)" "export interface Foo"
has "lists what a plugin registers" "$($foo plugin try $example 2>/dev/null)" '"name":"by"'
is "tries an interface" "$($foo plugin try $example '{"by": 3}' --call add 2>/dev/null | plutil -extract count raw -)" 3
exits "tries an unknown command" 64 $foo plugin try $example --run nonsense
exits "folder without a plugin" 64 $foo plugin install $dir
exits "restart of an unknown plugin" 64 $foo plugin restart no.such.plugin
exits "plugin that no source has" 64 $foo plugin install no.such.plugin
exits "address without https" 64 $foo plugin install http://127.0.0.1/a.zip
exits "removing an unknown plugin" 64 $foo plugin uninstall no.such.plugin
mkdir $dir/$temporary
print '{"id": "'$temporary'", "name": "E2E", "version": "1.0.0", "command": ["true"]}' > $dir/$temporary/plugin.json
ditto -ck --keepParent $dir/$temporary $dir/plugin.zip
exits "installs a zip file" 0 $foo plugin install $dir/plugin.zip
has "leaves it off" "$($foo plugin status | grep "^$temporary ")" "off "
exits "zip file that is there already" 64 $foo plugin install $dir/plugin.zip
exits "removes it" 0 $foo plugin uninstall $temporary
exits "links to a folder" 0 $foo plugin install $dir/$temporary
exits "removes the link" 0 $foo plugin uninstall $temporary
is "leaves the folder alone" "$(ls $dir/$temporary)" plugin.json
is "nothing is left" "$($foo plugin status | grep -c "^$temporary ")" 0
# Only the user can turn it on.
if $foo plugin status | grep -q '^counter  *running' && $foo plugin list counter 2>/dev/null | grep -q '^call  *counter '; then
    exits "installing again" 0 $foo plugin install $example
    is "a line for each plugin" "$($foo plugin list 2>/dev/null | grep -c '^counter ')" 1
    has "lists the arguments" "$($foo plugin list counter)" "by  integer"
    exits "usage of an unknown plugin" 64 $foo plugin list no.such.plugin
    is "arguments as JSON" "$($foo plugin list counter --json | tr -d ' \n' | grep -c '"default":1,.*"name":"by"')" 1
    count=$($foo plugin call counter get | plutil -extract count raw -)
    is "calls a plugin" "$($foo plugin call counter add '{"by": 2}' | plutil -extract count raw -)" $((count + 2))
    is "arguments from standard input" \
        "$(print '{"by": -2}' | $foo plugin call counter add - | plutil -extract count raw -)" $count
    exits "arguments that the plugin refuses" 64 $foo plugin call counter add '{"by": "a"}'
    exits "unknown interface" 64 $foo plugin call counter nonsense
    exits "arguments that the plugin does not know" 64 $foo plugin call counter add '{"to": 1}'
    exits "command of an unknown plugin" 64 $foo plugin run no.such.plugin open
    exits "unknown command of a plugin" 64 $foo plugin run counter nonsense
    exits "restart" 0 $foo plugin restart counter
    is "keeps its data" "$($foo plugin call counter get | plutil -extract count raw -)" $count
    has "log" "$($foo plugin log counter --lines 1)" "Counting from"
else
    print "  skipped the example: install $example, and turn it on"
fi

timer=$root/examples/plugins/timer
if $foo plugin status | grep -q '^timer  *running'; then
    # The user has the date in the clipboard only when they start it themselves.
    is "command that copies" "$($foo plugin run timer now | cut -c1-10)" "$(date +%Y-%m-%d)"
    exits "restart with an icon" 0 $foo plugin restart timer
else
    print "  skipped the menu bar: install $timer, and turn it on"
fi

# Never with the default model of the user, which may cost money.
if $foo plugin status | grep -q '^ask  *running' && [[ -n ${ask:-} ]]; then
    is "plugin uses a model" \
        "$($foo plugin call ask ask '{"question": "你好", "model": "e2e/test"}' | plutil -extract answer raw -)" \
        "user: 你好 (0 images)"
    has "plugin explains an error" "$($foo plugin call ask ask '{"question": "你好", "model": "e2e/none"}' 2>&1)" "e2e/none"
    : > $dir/server.log
    exits "plugin answers in time" 1 $foo plugin call ask ask '{"question": "slow", "model": "e2e/test"}' --timeout 1
    sleep 1
    is "ends the request of the plugin" "$(<$dir/server.log)" closed
else
    print "  skipped the API: install $root/examples/plugins/ask, turn it on, and see “AI models” above"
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
has "window is listed" "$($foo tool screenshot windows)" $window
output=$($foo tool screenshot window --window $window --no-shadow -o $dir/window.png)
is "prints the path" $output $dir/window.png
inspect $dir/window.png
is "window size" "$width×$height" "$((int(500 * scale)))×$((int(400 * scale)))"
$foo tool screenshot area --rect 100,180,300,200 -o $dir/area.heic >/dev/null
inspect $dir/area.heic
is "area size" "$width×$height" "$((int(300 * scale)))×$((int(200 * scale)))"
has "heic format" "$(file -b $dir/area.heic)" "HEIF"
$foo tool screenshot window --window $window --format jpeg -o - > $dir/pipe.jpg
has "jpeg to standard output" "$(file -b $dir/pipe.jpg)" "JPEG"
text=$($foo tool screenshot ocr $dir/window.png)
has "recognizes English" $text "Hello Foo"
has "recognizes Chinese" $text "你好世界"
has "recognizes standard input" "$($foo tool screenshot ocr - < $dir/window.png)" "Row 3"
has "history" "$($foo tool screenshot history --limit 5)" $dir/area.heic

print "Preview"
if [[ $open_modules != *\"tool.preview\"* ]]; then
    exits "not open" 6 $foo tool preview open $dir/window.png
else
    exits "file that does not exist" 64 $foo tool preview open $dir/none.png
    # The windows stay open, so another run needs other names.
    name=e2e-preview-$$
    # Counts the windows with this title.
    titled() { $foo tool screenshot windows | grep -c -- "$1\$" }
    print 'let answer = 42' > $dir/$name.swift
    cp $dir/window.png $dir/$name.png
    exits "opens code" 0 $foo tool preview open $dir/$name.swift
    sleep 1
    is "window of the code" "$(titled $name.swift)" 1
    exits "opens the same file" 0 $foo tool preview open $dir/$name.swift
    is "still one window" "$(titled $name.swift)" 1
    exits "opens an image" 0 $foo tool preview open $dir/$name.png
    sleep 1
    line=$($foo tool screenshot windows | grep -m1 "$name.png\$")
    $foo tool screenshot window --window ${line%% *} -o $dir/preview.png >/dev/null
    has "shows the image" "$($foo tool screenshot ocr $dir/preview.png)" "Hello Foo"
fi

# Without a sound, because of the volume.
print "Speech"
if [[ $open_modules != *\"tool.speech\"* ]]; then
    exits "not open" 6 $foo tool speech voices
else
    has "lists voices" "$($foo tool speech voices)" "en-US"
    exits "empty text" 64 $foo tool speech say " "
    exits "unknown voice" 64 $foo tool speech say --voice nobody Hello
    exits "speed out of range" 64 $foo tool speech say --rate 3 Hello
    zmodload zsh/datetime
    typeset -F began=$EPOCHREALTIME
    exits "reads to the end" 0 $foo tool speech say --volume 0 "This sentence takes more than one second."
    (( EPOCHREALTIME - began > 1 )) && pass "waits for the end" || fail "waits for the end" "returned at once"
    exits "reads standard input" 0 $foo tool speech say --volume 0 --rate 2 - <<< "你好"
    long=$(printf 'It goes on and on. %.0s' {1..40})
    began=$EPOCHREALTIME
    exits "does not wait" 0 $foo tool speech say --volume 0 --no-wait $long
    (( EPOCHREALTIME - began < 2 )) && pass "returns at once" || fail "returns at once" "took too long"
    $foo tool speech say --volume 0 "This one waits." 2>/dev/null & waiting=$!
    sleep 0.5
    exits "stops" 0 $foo tool speech stop
    wait $waiting
    is "stops what waits" $? 3
fi

print "Recordings"
open_window 600 120 400 300 30 animate
$foo tool recording start window --window $window --system-audio -o $dir/video.mov >/dev/null
has "status while recording" "$($foo tool recording status)" "recording"
exits "second recording" 1 $foo tool recording start screen
sleep 2
$foo tool recording pause
sleep 2
$foo tool recording resume
sleep 2
output=$($foo tool recording stop)
is "prints the path of the recording" $output $dir/video.mov
inspect $dir/video.mov
is "video size" "$width×$height" "$((int(400 * scale)))×$((int(300 * scale)))"
near "pause is left out" $seconds 4 0.8
is "system audio" $audio 1
$foo tool recording start area --rect 620,180,200,100 --no-system-audio --duration 2 -o $dir/area.mp4 >/dev/null
inspect $dir/area.mp4
near "fixed duration" $seconds 2 0.4
is "no audio" $audio 0
$foo tool recording export $dir/video.mov $dir/clip.gif --from 1 --to 2 --fps 10 --width 200 >/dev/null
inspect $dir/clip.gif
is "GIF size" "$width×$height" "200×150"
near "GIF frames" $frames 10 1
near "GIF duration" $seconds 1 0.15
$foo tool recording export $dir/video.mov $dir/clip.mp4 --from 1 --to 2.5 >/dev/null
inspect $dir/clip.mp4
near "trimmed duration" $seconds 1.5 0.15

# Last, because the window stays open and would cover the others.
if $foo plugin list counter 2>/dev/null | grep -q '^run  *counter  *open'; then
    print "Plugin window"
    # The test windows float, and may be at the same place.
    for pid in $windows; do kill $pid 2>/dev/null; done
    # macOS then brings the app before them to the front, which may take a moment.
    sleep 1
    exits "opens" 0 $foo plugin run counter open
    sleep 1
    # Its page stops while the window is covered by another app.
    is "in front of other apps" "$($dir/front $app_pid)" $app_pid
    exits "opens again" 0 $foo plugin run counter open
    # Foo leaves out its panels, but not the windows of plugins.
    line=$($foo tool screenshot windows | grep -m1 计数器)
    frame=$(print -r -- $line | grep -oE -m1 -- '-?[0-9]+,-?[0-9]+,[0-9]+,[0-9]+')
    $foo tool screenshot window --window ${line%% *} -o $dir/plugin.png >/dev/null
    has "screenshot of the window" "$($foo tool screenshot ocr $dir/plugin.png)" 计数器
    $foo tool screenshot area --rect $frame -o $dir/plugin-area.png >/dev/null
    has "screenshot of the area" "$($foo tool screenshot ocr $dir/plugin-area.png)" 计数器
    $foo tool recording start area --rect $frame --no-system-audio --duration 1 -o $dir/plugin.mp4 >/dev/null
    $foo tool recording export $dir/plugin.mp4 $dir/plugin.gif --fps 5 >/dev/null
    # The few colors of a GIF make the last character hard to read.
    has "recording of the area" "$($foo tool screenshot ocr $dir/plugin.gif)" 计数
fi

# After the plugin, because this brings Foo to the front.
print "Settings window"
exits "opens" 0 $foo app settings general
sleep 1
line=$($foo tool screenshot windows | grep -m1 -E '(General|通用)$')
$foo tool screenshot window --window ${line%% *} -o $dir/settings.png >/dev/null
is "screenshot of the settings" "$($foo tool screenshot ocr $dir/settings.png | grep -cE '^(General|通用)$' | sed 's/[1-9][0-9]*/yes/')" yes

print
print "$passed passed, $failed failed"
(( failed == 0 ))
