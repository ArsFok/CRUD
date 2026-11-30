
#!/bin/sh

BASE_URL="http://127.0.0.1:8000"
CORS_ORIGIN="http://localhost:5500"

TMP_DIR=$(mktemp -d)
LAST_BODY="$TMP_DIR/response.json"

PASS=0
FAIL=0
SKIP=0
TEST_MOVIE_ID=""

# Удаляем тестовый фильм при завершении
cleanup() {
    if [ -n "$TEST_MOVIE_ID" ]; then
        curl -sS -o /dev/null \
            -X DELETE "$BASE_URL/api/movies/$TEST_MOVIE_ID" \
            >/dev/null 2>&1
    fi

    rm -rf "$TMP_DIR"
}

trap cleanup EXIT

# Вывод результатов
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

# Отправка HTTP-запроса и проверка статуса
request() {
    TEST_NAME="$1"
    EXPECTED_STATUS="$2"
    shift 2

    LAST_STATUS=$(curl -sS \
        -o "$LAST_BODY" \
        -w '%{http_code}' "$@")

    CURL_RESULT=$?

    if [ "$CURL_RESULT" -ne 0 ]; then
        fail "$TEST_NAME: сервер недоступен"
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

# Проверка формата ошибок
check_error_format() {
    CHECK_NAME="$1"

    python3 - "$LAST_BODY" >/dev/null 2>&1 <<'PY'
import json
import sys

with open(sys.argv[1]) as file:
    data = json.load(file)

if not isinstance(data, dict):
    sys.exit(1)

if not isinstance(data.get("error"), str):
    sys.exit(1)

if not isinstance(data.get("details"), list):
    sys.exit(1)
PY

    if [ "$?" -eq 0 ]; then
        pass "$CHECK_NAME"
    else
        fail "$CHECK_NAME: неправильный формат JSON"
        cat "$LAST_BODY"
        echo
    fi
}


echo
echo "=================================="
echo "       CINEMABASE API TESTS"
echo "=================================="
echo


# 1. Получение всех фильмов
request "GET: список фильмов" 200 \
    "$BASE_URL/api/movies"


# 2. Создание тестового фильма
echo
echo "--- CRUD TESTS ---"

TEST_TITLE="CinemaBase SH test $$"

CREATE_JSON=$(printf \
    '{"title":"%s","year":2020,"rating":7.5,"watched":false}' \
    "$TEST_TITLE")

if request "POST: создание фильма" 201 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d "$CREATE_JSON"
then

    TEST_MOVIE_ID=$(python3 -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["id"])' \
        "$LAST_BODY" 2>/dev/null)

    if [ -n "$TEST_MOVIE_ID" ]; then

        CREATED_ID="$TEST_MOVIE_ID"

        # 3. Получение фильма по ID
        request "GET: фильм по ID" 200 \
            "$BASE_URL/api/movies/$CREATED_ID"

        # 4. Полная замена фильма
        request "PUT: полная замена" 200 \
            -X PUT "$BASE_URL/api/movies/$CREATED_ID" \
            -H "Content-Type: application/json" \
            -d '{"title":"Updated CinemaBase Test","year":2021,"rating":8.0,"watched":true}'

        # 5. Частичное обновление
        request "PATCH: частичное обновление" 200 \
            -X PATCH "$BASE_URL/api/movies/$CREATED_ID" \
            -H "Content-Type: application/json" \
            -d '{"rating":8.5}'

        # 6. PATCH с пустым JSON
        if request "PATCH: пустой объект" 400 \
            -X PATCH "$BASE_URL/api/movies/$CREATED_ID" \
            -H "Content-Type: application/json" \
            -d '{}'
        then
            check_error_format "PATCH: формат ошибки"
        fi

        # 7. PATCH с null
        if request "PATCH: значение null" 400 \
            -X PATCH "$BASE_URL/api/movies/$CREATED_ID" \
            -H "Content-Type: application/json" \
            -d '{"rating":null}'
        then
            check_error_format "PATCH null: формат ошибки"
        fi

        # 8. Удаление фильма
        if request "DELETE: удаление фильма" 204 \
            -X DELETE "$BASE_URL/api/movies/$CREATED_ID"
        then
            TEST_MOVIE_ID=""

            # 9. Проверка удаления
            request "GET: удалённый фильм" 404 \
                "$BASE_URL/api/movies/$CREATED_ID"
        fi

    else
        fail "Не удалось получить ID созданного фильма"
    fi

else
    skip "Тесты PUT, PATCH и DELETE: создание фильма не удалось"
fi


echo
echo "--- VALIDATION TESTS ---"

# 10. Отрицательная оценка
if request "POST: отрицательная оценка" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020,"rating":-5,"watched":false}'
then
    check_error_format "Отрицательная оценка: формат ошибки"
fi

# 11. Отсутствует обязательное поле
if request "POST: отсутствует title" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"year":2020,"rating":8,"watched":false}'
then
    check_error_format "Отсутствует title: формат ошибки"
fi

# 12. Пустое название
if request "POST: пустое название" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"   ","year":2020,"rating":8,"watched":false}'
then
    check_error_format "Пустое название: формат ошибки"
fi

# 13. Некорректный JSON
if request "POST: некорректный JSON" 400 \
    -X POST "$BASE_URL/api/movies" \
    -H "Content-Type: application/json" \
    -d '{"title":"Test","year":2020'
then
    check_error_format "Некорректный JSON: формат ошибки"
fi

# 14. Несуществующий фильм
request "GET: несуществующий ID" 404 \
    "$BASE_URL/api/movies/-2147483648"

# 15. Удаление несуществующего фильма
request "DELETE: несуществующий ID" 404 \
    -X DELETE "$BASE_URL/api/movies/-2147483648"


echo
echo "--- CORS TEST ---"

# 16. Проверка CORS
CORS_STATUS=$(curl -sS \
    -D "$TMP_DIR/headers" \
    -o "$TMP_DIR/cors_body" \
    -w '%{http_code}' \
    -X OPTIONS "$BASE_URL/api/movies" \
    -H "Origin: $CORS_ORIGIN" \
    -H "Access-Control-Request-Method: POST" \
    -H "Access-Control-Request-Headers: content-type")

CURL_RESULT=$?

if [ "$CURL_RESULT" -eq 0 ] && [ "$CORS_STATUS" = "200" ]; then

    if grep -Fqi \
        "access-control-allow-origin: $CORS_ORIGIN" \
        "$TMP_DIR/headers"
    then
        pass "CORS: разрешённый Origin"
    else
        fail "CORS: отсутствует Access-Control-Allow-Origin"
    fi

else
    fail "CORS: ошибка предварительного запроса"
fi


# Итог
echo
echo "=================================="
echo "             RESULTS"
echo "=================================="

printf "\033[32mУспешно: %s\033[0m\n" "$PASS"
printf "\033[31mОшибок:  %s\033[0m\n" "$FAIL"
printf "\033[33mПропущено: %s\033[0m\n" "$SKIP"

echo "=================================="

if [ "$FAIL" -eq 0 ]; then
    echo "ALL TESTS PASSED!"
    exit 0
else
    echo "SOME TESTS FAILED!"
    exit 1
fi
