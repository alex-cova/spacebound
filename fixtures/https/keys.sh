#!/bin/bash
# Makes an authority and the keys of Server.java in a new directory.
set -euo pipefail
DIR=$1
mkdir "$DIR"
cd "$DIR"

tool() { keytool -storetype PKCS12 -storepass password -keypass password "$@" 2>/dev/null; }

authority() { # name
  tool -genkeypair -keystore "$1.p12" -alias key -keyalg RSA -keysize 2048 -dname "CN=$1" -validity 700 \
    -ext bc:c=ca:true -ext ku:c=keyCertSign,cRLSign
  tool -exportcert -rfc -keystore "$1.p12" -alias key >"$1.pem"
}

KEY="-keyalg RSA -keysize 2048"
USE=serverAuth
server() { # name authority subject-alternative-names options...
  local name=$1 authority=$2 names=$3
  shift 3
  tool -genkeypair -keystore "$name.p12" -alias key $KEY \
    -dname "CN=$name, O=Spacebound, C=MX" -validity 700
  tool -certreq -keystore "$name.p12" -alias key >"$name.csr"
  tool -gencert -rfc -keystore "$authority.p12" -alias key -infile "$name.csr" -ext "san=$names" \
    -ext eku=$USE "$@" >"$name.pem"
  tool -importcert -noprompt -keystore "$name.p12" -alias authority -file "$authority.pem"
  tool -importcert -noprompt -keystore "$name.p12" -alias key -file "$name.pem"
}

authority authority
authority stranger
server trusted authority dns:localhost,ip:127.0.0.1,dns:*.example.test -validity 600 &
server other authority dns:other.test -validity 600 &
server expired authority dns:localhost -startdate -30d -validity 10 &
server untrusted stranger dns:localhost -validity 600 &
USE=clientAuth server client authority dns:client.test -validity 600 &
KEY="-keyalg EC -groupname secp256r1" server curve authority dns:curve.test,dns:localhost -validity 600 &
wait
tool -importcert -noprompt -keystore trust.p12 -alias authority -file authority.pem
