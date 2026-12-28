set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp kvm "$tmp/"
cd "$tmp"
cat > m1ddc <<'SH'
#!/bin/sh
case "$2" in
  list) echo '[1] DELL U4025QW (aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee)'; exit ;;
  aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee) ;;
  *) exit 1 ;;
esac
case "$3 $4" in
  'get input') echo "$MAIN" ;;
  'get pbp') if [ -f writes ] && grep -qx 'pbp 0' writes; then echo 0; else echo "$PBP"; fi ;;
  'get pbp-input') echo "$SUB" ;;
  set*) echo "$4 $5" >> writes ;;
  *) exit 1 ;;
esac
SH
chmod +x m1ddc
export MAIN=4369 SUB=25 PBP=0
./kvm leave hdmi
MAIN=25 ./kvm leave tb
[[ $(<writes) == $'input 25\ninput 17' ]]
rm writes
PBP=36 ./kvm leave hdmi
PBP=36 ./kvm leave tb
if ./kvm leave tb || ./kvm learn || SUB=15 ./kvm toggle || PBP=bad ./kvm leave hdmi; then exit 1; fi
[[ ! -e writes ]]
if PBP=33 ./kvm toggle; then exit 1; fi
./kvm toggle
PBP=36 ./kvm toggle
[[ $(<writes) == $'pbp 36\npbp 0' ]]
rm writes
MAIN=4377 SUB=17 ./kvm split
MAIN=4377 SUB=17 PBP=36 ./kvm split
MAIN=4377 SUB=17 PBP=36 ./kvm studio
./kvm studio
./kvm macbook
[[ $(<writes) == $'pbp 36\npbp 0\ninput 17\ninput 25' ]]
rm writes
PBP=39 ./kvm learn
./kvm toggle
[[ $(<writes) == 'pbp 39' ]]
print 'Passed'
