#!/usr/bin/env bash
# Lists the Debian packages of the running image that apt can upgrade, one
# "<package> <installed> -> <candidate>" per line. Runs as root inside the
# published image. The rebuild releases when it prints anything.
#
# What runs: nginx with the GeoIP2 module, which the documented config loads,
# and the cron jobs, curl for the database updates and logrotate. The other
# modules of the nginx image load only when a config names them. Packages
# count through the libraries these binaries link.
set -euo pipefail

binaries=(
    /usr/sbin/nginx
    /usr/lib/nginx/modules/ngx_http_geoip2_module.so
    /usr/bin/curl
    /usr/sbin/logrotate
)

# ldd lists every library a binary loads, directly or through another one.
# A binary that ldd cannot read fails the check: a gap must not look like "no updates".
linked=""
for binary in "${binaries[@]}"; do
    if [[ ! -f $binary ]] || ! out=$(ldd "$binary"); then
        echo "Cannot list the libraries of $binary" >&2
        exit 1
    fi
    linked+="$out"$'\n'
done
mapfile -t libraries < <(awk '$2 == "=>" && $3 ~ /^\// { print $3 }' <<< "$linked" | sort -u)

# dpkg knows a file by the path it installed. Since the merged /usr, a library
# found under /lib may be known under /usr/lib only, so ask for both. The
# GeoIP2 module is copied in and has no package: Renovate moves it.
owner() {
    dpkg -S "$1" 2> /dev/null || dpkg -S "$(readlink -f "$1")" 2> /dev/null || {
        echo "Not from a package, skipped: $1" >&2
        return 0
    }
}
packages=$(for file in "${binaries[@]}" "${libraries[@]}"; do
    owner "$file"
done | grep -v "^diversion by " | cut -d: -f1 | sort -u)
echo "Packages of the running image: $(echo "$packages" | paste -sd' ' -)" >&2

# A failed download must fail the check, not look like "no updates".
apt-get update -qq --error-on=any > /dev/null
# The simulation installs nothing. It follows the full-upgrade of the Dockerfile.
# "Inst <package> [<installed>] (<candidate> ...)".
apt-get -s dist-upgrade |
    awk 'NR == FNR { watched[$1] = 1; next }
        $1 == "Inst" && ($2 in watched) && $3 ~ /^\[/ {
            gsub(/[][()]/, "")
            print $2, $3, "->", $4
        }' <(echo "$packages") -
