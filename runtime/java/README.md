Java classes of Spacebound that replace JDK classes with the same names. They
put the TLS library of the system below `javax.net.ssl`, in place of the JDK's
own implementation of TLS. `runtime/classes` holds them compiled;
`scripts/build-runtime-classes.sh` compiles them again after a change.
