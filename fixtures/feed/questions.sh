J='Content-Type: application/json'
ask GET /items; ask GET "/items?page=1&size=2"; ask GET /items/2; ask GET /items/99; ask GET /items/x
ask GET /items/by/ann; ask GET /items/by/nobody
ask POST /items -H "$J" -d '{"title":"A third thing","author":"cid","votes":2,"created":"2026-03-04"}'
ask POST /items -H "$J" -d '{"title":"","author":"cid","votes":-1}'; ask POST /items -H "$J" -d '{"title":'
ask POST /items/two -H "$J" -d '[{"title":"one","author":"cid","votes":0},{"title":"two","author":"cid","votes":0}]'
ask POST /items/two -H "$J" -d "[{\"title\":\"one more\",\"author\":\"cid\",\"votes\":0},{\"title\":\"$(printf 'x%.0s' $(seq 90))\",\"author\":\"cid\",\"votes\":0}]"
ask GET /items/by/cid; ask POST /items/2/vote; ask POST /items/99/vote; ask GET /items/2
ask GET /items/events; ask GET /items/lines; ask GET /items/counted/abc; ask GET /items/counted/abc; ask GET /items/counted/abcd
printf 'a small file\n' > /tmp/feed-file.txt; ask POST /items/upload -F file=@/tmp/feed-file.txt -F 'note=with a note'
ask GET /f/hello/you; ask GET /f/page -H 'Accept: text/html'; ask GET /f/page -H 'Accept: application/json'; ask GET /f/fails
ask GET /f/me; ask GET /f/me -u ann:one; ask GET /f/me -u ann:two
ask GET "/f/relay?port=$PORT"; ask GET "/f/talk?port=$PORT"; ask GET /feed.css; ask GET /feed.css -I; ask GET /nothing -H 'Accept: text/html'
ask GET /items --compressed -H 'Accept-Encoding: gzip'; ask GET /items -H 'Accept: application/xml'; ask DELETE /items
ask GET /actuator/health; ask GET /actuator/info; ask GET /actuator
# The collector of the JVM has figures of its own, and it compiles.
echo "== the metrics"
curl -s -u ann:one "http://localhost:$PORT/actuator/metrics" | tr ',[]' '\n\n\n' | grep '\.' | grep -v 'jvm\.gc\|jvm\.compilation\|usage\.after\.gc' | sort
