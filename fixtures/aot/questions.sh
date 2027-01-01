json='Content-Type: application/json'
note='{"title":"list","lines":[{"text":"bread","weight":2},{"text":"tea","weight":3}]}'
ask GET /; ask GET /greet; ask GET '/greet?name=Ada'; ask GET '/greet?name=Grace'
ask GET '/greet?name=Bartholomew-Maximilian'
ask GET /settings
ask POST /notes/7 -H "$json" -d "$note"
ask POST /echo -H "$json" -d "$note"
ask POST /echo -H "$json" -d '{"title":"empty","lines":[]}'
ask POST /echo -H "$json" -d '{"title":'
ask POST /notes/x -H "$json" -d "$note"
ask DELETE /greet
ask GET /nothing
ask GET '/greet?name=%C3%85sa'; ask GET /greet; ask GET /
# Many at once: each tick of the clock is given out once.
seq 40 | xargs -P 10 -I{} curl -s -m 10 "http://127.0.0.1:$PORT/greet?name=n" | grep -o 'UTC#[0-9]*' | sort -u | wc -l
