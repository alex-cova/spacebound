Java classes of Spacebound that replace JDK classes with the same names.

- `javax/net/ssl` and `sun/security/ssl` put the TLS library of the system in
  place of the JDK's own implementation of TLS.
- The others are small versions of classes that need security providers, tables
  of Unicode or files of a JDK. They hold what reading a certificate needs.

`runtime/classes` has them compiled. After a change, compile them again with
`scripts/build-runtime-classes.sh`.
