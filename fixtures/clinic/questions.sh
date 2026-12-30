german='Accept-Language: de'
ask GET /; ask GET / -H "$german"
ask GET /owners; ask GET '/owners?page=2'; ask GET '/owners?lastName=Dav'
ask GET /owners/1; ask GET /owners/4; ask GET /owners/99
ask GET /owners/new
ask POST /owners/new -d 'firstName=Ann&lastName=&city=Rome&telephone=12'
ask POST /owners/new -H "$german" --data-urlencode 'firstName=Åsa' -d 'lastName=Berg&city=Oslo&telephone=x'
ask POST /owners/new --data-urlencode 'firstName=Åsa' -d 'lastName=Berg&city=Oslo&telephone=123456'
ask GET /owners/6
ask POST /owners/1/pets/1/visits -d 'date=2024-02-29&description=check+up'
ask GET /owners/1
# The page has dates, and a visitor's browser can ask for any language.
for language in pl ar-EG zh-Hant hi-IN xx; do ask GET /owners/1 -H "Accept-Language: $language"; done
ask POST /owners/1/pets/9/visits -d 'date=2024-02-29&description=x'
ask POST /owners/1/pets/1/visits -d 'date=2024-02-31&description=x'
ask GET /api/owners/3; ask GET '/api/cities?type=dog'; ask GET /nothing
