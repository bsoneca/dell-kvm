#!/bin/zsh -f
set -eu
cd "${0:A:h:h}"
spectron spec spectron/kvm.json
make build/test-network
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp kvm spectron/kvm.json "$tmp/"
build/test-network --trace > "$tmp/run.jsonl"
cd "$tmp"
# Record the controller's actual writes against a stateful two-input display.
cat > m1ddc <<'SH'
#!/bin/sh
set -eu
case "$2" in
  list) echo '[1] DELL U4025QW (aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee)'; exit ;;
  aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee) ;;
  *) exit 1 ;;
esac
case "$3 $4" in
  'get input'|'get pbp') cat "$4" ;;
  'get pbp-input') echo $((42 - $(cat input))) ;;
  'set pbp'|'set input') echo "$5" > "$4" ;;
  *) exit 1 ;;
esac
SH
chmod +x m1ddc
echo 17 > input
echo 0 > pbp
observe() {
    case "$(<input):$(<pbp)" in
        17:0) echo hdmi ;; 25:0) echo tb ;;
        17:36) echo split_hdmi ;; 25:36) echo split_tb ;;
        *) exit 1 ;;
    esac
}
state=$(observe)
echo "{\"machine\":\"display\",\"key\":1,\"to\":\"$state\",\"at\":0}" >> run.jsonl
step() {
    local event=$1 before=$state
    shift
    ./kvm "$@"
    state=$(observe)
    printf '{"machine":"display","key":1,"from":"%s","event":"%s","to":"%s","at":0}\n' "$before" "$event" "$state" >> run.jsonl
}
step cross leave hdmi
step split split
step cross leave tb
step toggle toggle
step cross leave tb
step toggle toggle
step cross leave hdmi
step tb macbook
step hdmi studio
spectron trace run.jsonl --spec kvm.json --strict
