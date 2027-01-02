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
ask GET /shapes
ask POST /shapes -H "$json" -d '[{"kind":"circle","radius":2},{"kind":"square","side":3}]'
ask POST /shapes -H "$json" -d '[{"kind":"hexagon"}]'
ask POST /orders -H "$json" -d '{"item":"tea","count":2}'
ask POST /orders -H "$json" -d '{"item":" ","count":0}'
ask GET /boxes/3; ask GET /boxes/30
ask GET /hello; ask GET /hello -H 'Accept-Language: fr'
ask GET /words; ask GET /units
ask POST /ledger/tea/3; ask POST /ledger/bad/-1; ask POST /ledger/checked/0; ask GET /ledger
ask GET /cached/7; ask GET /cached/7; ask GET /cached/8
ask GET /async/Ada; ask GET /traced/Ada; ask GET /scoped; ask GET /scoped
ask POST /authors/Ada/Notes; ask POST /authors/Grace/Bugs; ask POST /authors/Ada/Engines
ask GET /authors; ask GET /authors/Ada; ask GET /authors/nobody; ask GET /authors/Ada/lazy
ask GET /references/Grace
ask GET /mapped; ask GET /annotations
# Many at once: each tick of the clock is given out once.
seq 40 | xargs -P 10 -I{} curl -s -m 10 "http://127.0.0.1:$PORT/greet?name=n" | grep -o 'UTC#[0-9]*' | sort -u | wc -l
