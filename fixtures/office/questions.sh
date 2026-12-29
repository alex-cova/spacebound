json='Content-Type: application/json' user=ann:one admin=bob:two
actuator() { curl -s -m 10 -u "$admin" "http://127.0.0.1:$PORT/actuator$1"; }
ask GET /open/settings; ask GET /open/rooms/1; ask GET /open/rooms/1; ask GET /open/rooms/7; ask GET '/open/clean?number=2'
ask GET /me; ask GET /me -u $user; ask GET /me -u $admin; ask GET /me -u ann:wrong
ask POST /rooms/1/booking -u $user; ask POST /rooms/2/booking -u $user; ask POST /rooms/2/booking -u $admin
ask POST /open/echo -H "$json" -d '{"number":4,"name":"x","tags":["a"]}'; ask POST /open/echo -H "$json" -d '{"number":'
ask GET "/open/relay?port=$PORT"; ask GET /open/events; ask GET /open/counts
ask GET /actuator/health; ask GET /actuator/info; ask GET /actuator/info -u $user; ask GET /actuator/info -u $admin
ask GET /actuator/caches -u $admin; ask GET /actuator/scheduledtasks -u $admin; ask GET /actuator/loggers/com.example -u $admin
ask POST /actuator/loggers/com.example -u $admin -H "$json" -d '{"configuredLevel":"DEBUG"}'; ask GET /actuator/loggers/com.example -u $admin
ask GET /actuator/metrics/office.echoes -u $admin
# The JVM has the methods of a class in no particular order, and so the links of an endpoint: one to a line, with its name.
echo "== the endpoints"; actuator '' | tr '}' '\n' | sed 's/^,//' | sort
# The collector of the JVM has figures of its own, and it compiles.
echo "== the metrics"; actuator /metrics | tr ',[]' '\n\n\n' | grep '\.' | grep -v 'jvm\.gc\|jvm\.compilation\|usage\.after\.gc' | sort
for name in disk.total jvm.memory.used process.cpu.time process.files.open system.cpu.count; do
  echo "== $name"; actuator "/metrics/$name" | grep -c '"value":[1-9]'
done
echo "== the beans"; actuator /beans | tr ',' '\n' | grep -c '"scope"'
echo "== the threads"; actuator /threaddump | tr ',' '\n' | grep '"threadName":"\(http\|scheduling\|task\|main\|container\)' | sed 's/[0-9]*"$//' | sort -u
