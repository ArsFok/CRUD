import logging
import os

from fastapi import FastAPI, HTTPException, Response, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from pydantic import BaseModel, ConfigDict, Field, field_validator

from starlette.exceptions import HTTPException as StarletteHTTPException

from psycopg import sql

from db import get_connection


# Настройка логирования
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)


# Создание приложения
app = FastAPI()


# Настройка CORS
default_origins = (
    "http://localhost:5500,"
    "http://127.0.0.1:5500,"
    "http://localhost:5173,"
    "http://127.0.0.1:5173"
)

cors_origins = [
    origin.strip()
    for origin in os.getenv(
        "CORS_ORIGINS",
        default_origins
    ).split(",")
    if origin.strip()
]

app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"]
)


# Модель создания и полной замены фильма
class MovieCreate(BaseModel):

    model_config = ConfigDict(extra="forbid")

    title: str = Field(
        min_length=1,
        max_length=255
    )

    year: int = Field(
        ge=1888,
        le=2100
    )

    rating: float = Field(
        ge=0,
        le=10,
        allow_inf_nan=False
    )

    watched: bool = False

    @field_validator("title", mode="before")
    @classmethod
    def validate_title(cls, value):

        if isinstance(value, str):
            value = value.strip()

        return value


# Модель частичного обновления фильма
class MoviePatch(BaseModel):

    model_config = ConfigDict(extra="forbid")

    title: str | None = Field(
        default=None,
        min_length=1,
        max_length=255
    )

    year: int | None = Field(
        default=None,
        ge=1888,
        le=2100
    )

    rating: float | None = Field(
        default=None,
        ge=0,
        le=10,
        allow_inf_nan=False
    )

    watched: bool | None = None

    @field_validator("title", mode="before")
    @classmethod
    def validate_title(cls, value):

        if isinstance(value, str):
            value = value.strip()

        return value


# Формирование понятных сообщений об ошибках
def format_validation_error(error):

    error_type = error.get("type", "")
    location = error.get("loc", ())

    field = ".".join(
        str(part)
        for part in location
        if part not in ("body", "query", "path")
    )

    if error_type == "json_invalid":
        return "Некорректный JSON в теле запроса"

    if error_type == "missing":
        return f"Поле {field} обязательно для заполнения"

    if error_type == "string_too_short":
        return f"Поле {field} не может быть пустым"

    if error_type == "string_too_long":
        return f"Поле {field} превышает допустимую длину"

    if error_type in (
        "greater_than_equal",
        "less_than_equal",
        "greater_than",
        "less_than"
    ):
        return f"Поле {field} содержит недопустимое значение"

    if error_type in ("int_parsing", "int_type"):
        return f"Поле {field} должно быть целым числом"

    if error_type in ("float_parsing", "float_type"):
        return f"Поле {field} должно быть числом"

    if error_type in ("bool_parsing", "bool_type"):
        return f"Поле {field} должно иметь логическое значение"

    if error_type == "extra_forbidden":
        return f"Неизвестное поле: {field}"

    if error_type == "string_type":
        return f"Поле {field} должно быть строкой"

    return f"Некорректное значение поля {field}"


# Обработка ошибок валидации
@app.exception_handler(RequestValidationError)
async def validation_exception_handler(
    request: Request,
    exc: RequestValidationError
):

    details = [
        format_validation_error(error)
        for error in exc.errors()
    ]

    return JSONResponse(
        status_code=400,
        content={
            "error": "Validation failed",
            "details": details
        }
    )


# Обработка HTTP-ошибок
@app.exception_handler(StarletteHTTPException)
async def http_exception_handler(
    request: Request,
    exc: StarletteHTTPException
):

    error_names = {
        400: "Bad Request",
        404: "Not Found",
        405: "Method Not Allowed"
    }

    return JSONResponse(
        status_code=exc.status_code,
        content={
            "error": error_names.get(
                exc.status_code,
                "HTTP error"
            ),
            "details": [str(exc.detail)]
        }
    )


# Обработка внутренних ошибок сервера
@app.exception_handler(Exception)
async def internal_exception_handler(
    request: Request,
    exc: Exception
):

    logger.exception("Internal server error")

    return JSONResponse(
        status_code=500,
        content={
            "error": "Internal Server Error",
            "details": [
                "Внутренняя ошибка сервера"
            ]
        }
    )


# GET — получение всех фильмов
@app.get("/api/movies")
def get_movies():

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute("""
                SELECT id, title, year, rating, watched
                FROM movies
                ORDER BY id;
            """)

            movies = cursor.fetchall()

    return movies


# GET — получение фильма по ID
@app.get("/api/movies/{movie_id}")
def get_movie(movie_id: int):

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute("""
                SELECT id, title, year, rating, watched
                FROM movies
                WHERE id = %s;
            """, (movie_id,))

            movie = cursor.fetchone()

    if movie is None:
        raise HTTPException(
            status_code=404,
            detail="Movie not found"
        )

    return movie


# POST — создание фильма
@app.post("/api/movies", status_code=201)
def create_movie(movie: MovieCreate):

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute("""
                INSERT INTO movies (title, year, rating, watched)
                VALUES (%s, %s, %s, %s)
                RETURNING id, title, year, rating, watched;
            """, (
                movie.title,
                movie.year,
                movie.rating,
                movie.watched
            ))

            new_movie = cursor.fetchone()

    return new_movie


# PUT — полная замена фильма
@app.put("/api/movies/{movie_id}")
def replace_movie(movie_id: int, movie: MovieCreate):

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute("""
                UPDATE movies
                SET title = %s,
                    year = %s,
                    rating = %s,
                    watched = %s
                WHERE id = %s
                RETURNING id, title, year, rating, watched;
            """, (
                movie.title,
                movie.year,
                movie.rating,
                movie.watched,
                movie_id
            ))

            updated_movie = cursor.fetchone()

    if updated_movie is None:
        raise HTTPException(
            status_code=404,
            detail="Movie not found"
        )

    return updated_movie


# PATCH — частичное обновление фильма
@app.patch("/api/movies/{movie_id}")
def update_movie(movie_id: int, movie: MoviePatch):

    update_data = movie.model_dump(
        exclude_unset=True
    )

    if not update_data:
        raise HTTPException(
            status_code=400,
            detail="Необходимо передать хотя бы одно поле"
        )

    # Запрещаем явно передавать null
    for field, value in update_data.items():

        if value is None:
            raise HTTPException(
                status_code=400,
                detail=f"Поле {field} не может быть null"
            )

    set_clause = sql.SQL(", ").join(
        sql.SQL("{} = %s").format(
            sql.Identifier(field)
        )
        for field in update_data
    )

    query = sql.SQL("""
        UPDATE movies
        SET {}
        WHERE id = %s
        RETURNING id, title, year, rating, watched;
    """).format(set_clause)

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute(
                query,
                (*update_data.values(), movie_id)
            )

            updated_movie = cursor.fetchone()

    if updated_movie is None:
        raise HTTPException(
            status_code=404,
            detail="Movie not found"
        )

    return updated_movie


# DELETE — удаление фильма
@app.delete("/api/movies/{movie_id}", status_code=204)
def delete_movie(movie_id: int):

    with get_connection() as connection:
        with connection.cursor() as cursor:

            cursor.execute("""
                DELETE FROM movies
                WHERE id = %s
                RETURNING id;
            """, (movie_id,))

            deleted_movie = cursor.fetchone()

    if deleted_movie is None:
        raise HTTPException(
            status_code=404,
            detail="Movie not found"
        )

    return Response(status_code=204)


# Подключение Frontend
app.mount(
    "/",
    StaticFiles(directory="frontend", html=True),
    name="frontend"
)
