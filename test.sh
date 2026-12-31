#!/bin/zsh
# Runs the browser code against pages on local servers. Parts are independent and run together.
cd "${0:A:h}"
T=$(mktemp -d)
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/{Picker,Blocker,Browser,Tab,Downloads}.swift Tests/main.swift -o $T/tests || exit 1
part() {
  python3 Tests/server.py $T/$1.port $T/$1.log & local server=$!
  while [[ ! -s $T/$1.port ]]; do sleep 0.1; done
  perl -e 'alarm 50; exec @ARGV' $T/tests $(<$T/$1.port) $T/$1.log $T/$1 $1 > $T/$1.out 2>&1
  local result=$?
  kill $server
  return $result
}
jobs=()
for p in blocking picker tabs layout private; do part $p & jobs+=($!); done
bad=0
for j in $jobs; do wait $j || bad=1; done
for p in blocking picker tabs layout private; do echo "== $p"; cat $T/$p.out; done
rm -rf $T
exit $bad
