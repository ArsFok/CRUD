
#!/bin/sh

# ==========================================
# CINEMABASE — AUTOMATED API TESTS
# ==========================================

BASE_URL="http://127.0.0.1:8000"
CORS_ORIGIN="http://localhost:5500"

TMP_DIR=$(mktemp -d) || exit 1
LAST_BODY="$TMP_DIR/response.json"

PASS=0
FAIL=0
SKIP=0

TEST_MOVIE_IDS=""
LAST_CREATED_ID=""
FIRST_ID=""

# ==========================================
# CLEANUP
# ==========================================

cleanup() {

    # Удаляем все созданные тестовые записи
    for movie_id in $TEST_MOVIE_IDS; do

        curl -sS --max-time 3 \
            -o /dev/null \
            -X DELETE "$BASE_URL/api/movies/$movie_id" \
            >/dev/null 2>&1

    done

    rm -rf "$TMP_DIR"
}

trap cleanup EXIT


# ==========================================
# TEST RESULT FUNCTIONS
# ==========================================

pass() {
    PASS=$((PASS + 1))
    printf "\033[32m[PASS]\033[0m %s\n" "$1"
}

fail() {
    FAIL=$((FAIL + 1))
    printf "\033[31m[FAIL]\033[0m %s\n" "$1"
}

skip() {
    SKIP=$((SKIP + 1))
    printf "\033[33m[SKIP]\033[0m %s\n" "$1"
}


# ==========================================
# HTTP REQUEST
# ==========================================

request() {

    TEST_NAME="$1"
    EXPECTED_STATUS="$2"

    shift 2

    LAST_STATUS=$(curl \
        --connect-timeout 3 \
        --max-time 10 \
        -sS \
        -o "$LAST_BODY" \
        -w '%{http_code}' \
        "$@" 2>"$TMP_DIR/curl_error")

    CURL_EXIT=$?

    if [ "$CURL_EXIT" -ne 0 ]; then

        fail "$TEST_NAME: ошибка соединения"

        cat "$TMP_DIR/curl_error"

        return 1

    fi

    if [ "$LAST_STATUS" = "$EXPECTED_STATUS" ]; then

        pass "$TEST_NAME (HTTP $LAST_STATUS)"

        return 0

    fi

    fail "$TEST_NAME: ожидали $EXPECTED_STATUS, получили $LAST_STATUS"

    cat "$LAST_BODY"
    echo

    return 1
}


# ==========================================
# JSON VALIDATION
# ==========================================

check_json() {

    CHECK_NAME="$1"
    CHECK_MODE="$2"

    shift 2

    if python3 - "$LAST_BODY" "$CHECK_MODE" "$@" <<'PY'
import json
import sys

path, mode, *args = sys.argv[1:]

try:

    with open(path, encoding="utf-8") as file:
        data = json.load(file)

    if mode == "list":

        assert isinstance(data, list)

        assert all(
            isinstance(movie, dict)
            for movie in data
        )

    elif mode == "list_contains":

        expected_id = int(args[0])

        assert isinstance(data, list)

        assert any(
            movie.get("id") == expected_id
            for movie in data
        )

    elif mode == "error":

        assert isinstance(data, dict)

        assert isinstance(data.get("error"), str)

        assert isinstance(data.get("details"), list)

        assert len(data["details"]) > 0

    elif mode == "new_movie":

        title, year, rating, watched = args

        assert type(data.get("id")) is int
        assert data["id"] > 0

        assert data["title"] == title
        assert data["year"] == int(year)
        assert float(data["rating"]) == float(rating)
        assert data["watched"] == (watched == "true")

    elif mode == "movie":

        expected_id, title, year, rating, watched = args

        assert data["id"] == int(expected_id)
        assert data["title"] == title
        assert data["year"] == int(year)
        assert float(data["rating"]) == float(rating)
        assert data["watched"] == (watched == "true")

    elif mode == "id_greater":

        previous_id = int(args[0])

        assert type(data.get("id")) is int

        assert data["id"] > previous_id

    else:

        raise ValueError("Unknown validation mode")

except Exception as error:

    print(f"Ошибка проверки JSON: {error}", file=sys.stderr)

    sys.exit(1)

PY
    then

        pass "$CHECK_NAME"

    else

        fail "$CHECK_NAME"

        cat "$LAST_BODY"
        echo

        return 1

    fi
}


# ==========================================
# ERROR RESPONSE VALIDATION
# ==========================================

expect_error() {

    TEST_NAME="$1"
    EXPECTED_STATUS="$2"

    shift 2

    if request "$TEST_NAME" "$EXPECTED_STATUS" "$@"; then

        check_json "$TEST_NAME: формат ошибки" error

    fi
}


# ==========================================
# CREATE TEST MOVIE
# ==========================================

create_movie() {

    CREATE_NAME="$1"
    CREATE_JSON="$2"

    LAST_CREATED_ID=""

    if request "$CREATE_NAME" 201 \
        -X POST "$BASE_URL/api/movies" \
        -H "Content-Type: application/json" \
        -d "$CREATE_JSON"
    then

        LAST_CREATED_ID=$(python3 -c \
            'import json,sys; print(json.load(open(sys.argv[1]))["id"])' \
            "$LAST_BODY" 2>/dev/null)

        if [ -z "$LAST_CREATED_ID" ]; then

            fail "Не удалось получить ID созданного фильма"

            return 1

        fi

        TEST_MOVIE_IDS="$TEST_MOVIE_IDS $LAST_CREATED_ID"

        return 0

    fi

    return 1
}


# ==========================================
# CHECK EMPTY RESPONSE
# ==========================================

check_empty_response() {

    if python3 - "$LAST_BODY" <<'PY'
import os
import sys

sys.exit(
    0 if os.path.getsize(sys.argv[1]) == 0 else 1
)
PY
    then

        pass "DELETE: пустое тело ответа"

    else

        fail "DELETE: ответ должен быть пустым"

    fi
}


# ==========================================
# START TESTS
# ==========================================

echo
echo "=========================================="
echo "          CINEMABASE API TESTS"
echo "=========================================="
echo


# Проверка необходимых инструментов

for dependency in curl python3; do

    if ! command -v "$dependency" >/dev/null 2>&1; then

        echo "ERROR: Не найдена программа $dependency"

        exit 1

    fi

done


# Проверка доступности сервера

if ! curl -sS \
    --connect-timeout 3 \
    --max-time 5 \
    -o /dev/null \
    "$BASE_URL/api/movies"
then

    echo "ERROR: FastAPI недоступен!"
    echo "Сначала запусти сервер:"
    echo "python -m uvicorn main:app --reload"

    exit 1

fi


# ==========================================
# FRONTEND TESTS
# ==========================================

echo
echo "--- FRONTEND TESTS ---"


if request "Главная страница" 200 "$BASE_URL/"; then

    if grep -qi "<html" "$LAST_BODY"; then

        pass "Главная страница: HTML получен"

    else

        fail "Главная страница: HTML отсутствует"

    fi

fi


request "Загрузка CSS" 200 "$BASE_URL/style.css"

request "Загрузка JavaScript" 200 "$BASE_URL/app.js"


# ==========================================
# GET TESTS
# ==========================================

echo
echo "--- GET TESTS ---"


if request "GET: список фильмов" 200 \
    "$BASE_URL/api/movies"
then

    check_json "GET: корректный JSON-массив" list

fi


# ==========================================
# CRUD TESTS
# ==========================================

echo
echo "--- CRUD TESTS ---"


TEST_TITLE="CinemaBase API Test $$"

CREATE_JSON=$(python3 -c '
import json,sys
print(json.dumps({
    "title": sys.argv[1],
    "year": 2020,
    "rating": 7.5,
    "watched": False
}))
' "$TEST_TITLE")


if create_movie "POST: создание фильма" "$CREATE_JSON"; then

    FIRST_ID="$LAST_CREATED_ID"

    # Проверка ответа POST

    check_json "POST: корректность созданного фильма" \
        new_movie "$TEST_TITLE" 2020 7.5 false


    # GET одного фильма

    if request "GET: фильм по ID" 200 \
        "$BASE_URL/api/movies/$FIRST_ID"
    then

        check_json "GET: корректность данных фильма" \
            movie "$FIRST_ID" "$TEST_TITLE" 2020 7.5 false

    fi


    # GET списка после создания

    if request "GET: список после создания" 200 \
        "$BASE_URL/api/movies"
    then

        check_json "GET: созданный фильм присутствует в списке" \
            list_contains "$FIRST_ID"

    fi


    # PUT — полная замена

    if request "PUT: полная замена" 200 \
        -X PUT "$BASE_URL/api/movies/$FIRST_ID" \
        -H "Content-Type: application/json" \
        -d '{"title":"Updated CinemaBase Test","year":2021,"rating":8.0,"watched":true}'
    then

        check_json "PUT: все поля обновлены" \
            movie "$FIRST_ID" "Updated CinemaBase Test" 2021 8.0 true

    fi


    # PATCH — частичное обновление

    if request "PATCH: изменение рейтинга" 200 \
        -X PATCH "$BASE_URL/api/movies/$FIRST_ID" \
        -H "Content-Type: application/json" \
        -d '{"rating":8.5}'
    then

        check_json "PATCH: остальные поля сохранены" \
            movie "$FIRST_ID" "Updated CinemaBase Test" 2021 8.5 true

    fi


    # PATCH — пустой объект

    expect_error "PATCH: пустой объект" 400 \
        -X PATCH "$BASE_URL/api/movies/$FIRST_ID" \
        -H "Content-Type: application/json" \
        -d '{}'


    # PATCH — null

    expect_error "PATCH: значение null" 400 \
        -X PATCH "$BASE_URL/api/movies/$FIRST_ID" \
        -H "Content-Type: application/json" \
        -d '{"rating":null}'


    # DELETE

    if request "DELETE: удаление фильма" 204 \
        -X DELETE "$BASE_URL/api/movies/$FIRST_ID"
    then

        check_empty_response

        FIRST_DELETED=1

    else

        FIRST_DELETED=0

    fi


    # GET удалённого фильма

    expect_error "GET: проверка удаления" 404 \
        "$BASE_URL/api/movies/$FIRST_ID"


else

    FIRST_DELETED=0

    skip "CRUD: создание фильма не удалось"

fi


# ==========================================
# ID SEQUENCE TEST
# ==========================================

echo
echo "--- ID SEQUENCE TEST ---"


if [ "$FIRST_DELETED" -eq 1 ]; then

    SECOND_JSON='{
        "title":"CinemaBase ID Sequence Test",
        "year":2022,
        "rating":8.0,
        "watched":false
    }'

    if create_movie "POST: повторное создание" "$SECOND_JSON"; then

        SECOND_ID="$LAST_CREATED_ID"

        check_json "ID: новый идентификатор не переиспользован" \
            id_greater "$FIRST_ID"

        if request "DELETE: удаление второй тестовой записи" 204 \
            -X DELETE "$BASE_URL/api/movies/$SECOND_ID"
        then

            check_empty_response

        fi

    fi

else

    skip "ID sequence: предыдущая запись не была удалена"

fi


# ==========================================
# VALIDATION TESTS
# ==========================================

echo
echo "--- VALIDATION TESTS ---"


# Отрицательный рейтинг

expect_error "POST: отрицательный рейтинг" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020,"rating":-5,"watched":false}'


# Рейтинг больше 10

expect_error "POST: рейтинг больше 10" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020,"rating":11,"watched":false}'


# Отсутствует title

expect_error "POST: отсутствует title" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"year":2020,"rating":8,"watched":false}'


# Пустое название

expect_error "POST: пустое название" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"   ","year":2020,"rating":8,"watched":false}'


# Слишком длинное название

LONG_TITLE_JSON=$(python3 - <<'PY'
import json

print(json.dumps({
    "title": "A" * 256,
    "year": 2020,
    "rating": 8,
    "watched": False
}))
PY
)

expect_error "POST: название длиннее 255 символов" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d "$LONG_TITLE_JSON"


# Год меньше 1888

expect_error "POST: год меньше 1888" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":1887,"rating":8,"watched":false}'


# Год больше 2100

expect_error "POST: год больше 2100" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2101,"rating":8,"watched":false}'


# Неизвестное поле

expect_error "POST: неизвестное поле" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020,"rating":8,"watched":false,"unknown":true}'


# Некорректный JSON

expect_error "POST: некорректный JSON" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020'


# ==========================================
# NOT FOUND TESTS
# ==========================================

echo
echo "--- NOT FOUND TESTS ---"


expect_error "GET: несуществующий ID" 404 \
    "$BASE_URL/api/movies/-2147483648"


expect_error "DELETE: несуществующий ID" 404 \
    -X DELETE "$BASE_URL/api/movies/-2147483648"


expect_error "PUT: несуществующий ID" 404 \
    -X PUT "$BASE_URL/api/movies/-2147483648" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020,"rating":8,"watched":false}'


expect_error "PATCH: несуществующий ID" 404 \
    -X PATCH "$BASE_URL/api/movies/-2147483648" \
    -H "Content-Type: application/json" \
    -d '{"rating":8}'


expect_error "GET: некорректный ID" 400 \
    "$BASE_URL/api/movies/not-a-number"


# ==========================================
# CORS TEST
# ==========================================

echo
echo "--- CORS TEST ---"


CORS_STATUS=$(curl \
    --connect-timeout 3 \
    --max-time 10 \
    -sS \
    -D "$TMP_DIR/cors_headers" \
    -o "$TMP_DIR/cors_body" \
    -w '%{http_code}' \
    -X OPTIONS "$BASE_URL/api/movies" \
    -H "Origin: $CORS_ORIGIN" \
    -H "Access-Control-Request-Method: POST" \
    -H "Access-Control-Request-Headers: content-type" \
    2>"$TMP_DIR/curl_error")

CURL_EXIT=$?

if [ "$CURL_EXIT" -eq 0 ] && [ "$CORS_STATUS" = "200" ]; then

    if grep -Fqi \
        "access-control-allow-origin: $CORS_ORIGIN" \
        "$TMP_DIR/cors_headers"
    then

        pass "CORS: разрешённый Origin"

    else

        fail "CORS: отсутствует Access-Control-Allow-Origin"

    fi

else

    fail "CORS: ошибка предварительного запроса"

fi


# ==========================================
# FINAL RESULTS
# ==========================================

echo
echo "=========================================="
echo "              TEST RESULTS"
echo "=========================================="

printf "\033[32mУспешно:  %s\033[0m\n" "$PASS"
printf "\033[31mОшибок:   %s\033[0m\n" "$FAIL"
printf "\033[33mПропущено: %s\033[0m\n" "$SKIP"

echo "=========================================="

if [ "$FAIL" -eq 0 ] && [ "$SKIP" -eq 0 ]; then

    echo
    echo "ALL TESTS PASSED!"
    exit 0

else

    echo
    echo "SOME TESTS FAILED!"
    exit 1

fi
