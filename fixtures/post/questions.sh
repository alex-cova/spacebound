json='Content-Type: application/json' url=http://127.0.0.1:$PORT files=$(mktemp -d)
ask GET /letters; ask GET /letters/2; ask GET /letters/9; ask GET /letters/x; ask GET /page; ask GET /page.html
ask POST /letters -H "$json" -d '{"sender":"eve","subject":"Zürich","weight":1.25}'
ask POST /letters -H "$json" -d '{"sender":"eve","subject":"Zürich"}'
ask POST /letters -H "$json" -d '{"sender":"","subject":"x","weight":-1}'
ask PUT /letters -H "$json" -d '[{"sender":"a","subject":"1"},{"sender":"b","subject":"2"}]'
ask PUT /letters -H "$json" -d '[{"sender":"c","subject":"3"},{"sender":"a","subject":"1"}]'
ask GET /letters
# Tokens: none, a good one, a changed one, one that has ended, one for something else.
ask GET /private/name -i
token=$(curl -s -d 'name=ann' $url/token); ask GET /private/name -H "Authorization: Bearer $token"
ask GET /private/name -i -H "Authorization: Bearer ${token%????}AAAA"
token=$(curl -s -d 'name=ann&seconds=-500' $url/token); ask GET /private/name -i -H "Authorization: Bearer $token"
token=$(curl -s -d 'name=ann&scope=read' $url/token); ask GET /private/name -i -H "Authorization: Bearer $token"
(cd "$files"; printf 'some text\n' >note.txt; head -c 200000 /dev/zero >big
  ask POST /upload -F 'file=@note.txt;type=text/plain' -F 'note=grüß'; ask POST /upload -F file=@big; ask POST /upload)
echo "== a stream"; curl -s $url/stream | cksum; curl -s --compressed -D "$files/head" $url/stream | cksum; grep -i 'encoding\|kind' "$files/head"
ask GET "/talk?port=$PORT"; ask DELETE /letters; ask OPTIONS /letters; ask HEAD /page.html -I
rm -rf "$files"
