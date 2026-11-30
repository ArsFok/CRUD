
const API_URL = "/api/movies";

const movieList = document.querySelector("#movies-list");
const movieForm = document.querySelector("#movie-form");
const statusMessage = document.querySelector("#status");
const refreshButton = document.querySelector("#refresh-button");

// Модальное окно редактирования
const editModal = document.querySelector("#edit-modal");
const editForm = document.querySelector("#edit-form");
const editTitle = document.querySelector("#edit-title");
const editYear = document.querySelector("#edit-year");
const editRating = document.querySelector("#edit-rating");
const editWatched = document.querySelector("#edit-watched");
const editError = document.querySelector("#edit-error");
const saveEditButton = document.querySelector("#save-edit");

// Модальное окно удаления
const deleteModal = document.querySelector("#delete-modal");
const deleteMessage = document.querySelector("#delete-message");
const deleteError = document.querySelector("#delete-error");
const confirmDeleteButton = document.querySelector("#confirm-delete");


// Текущие операции
let editingMovieId = null;
let deletingMovieId = null;

let isEditSaving = false;
let isDeleteSaving = false;


// Отображение сообщений
function showStatus(message, isError = false) {

    statusMessage.textContent = message;
    statusMessage.classList.toggle("error", isError);

}


// Управление прокруткой страницы
function updateModalState() {

    const isModalOpen =
        !editModal.hidden || !deleteModal.hidden;

    document.body.classList.toggle(
        "modal-open",
        isModalOpen
    );

}


// Универсальная функция HTTP-запросов
async function apiRequest(url, method = "GET", body = null) {

    const options = {
        method: method
    };

    if (body !== null) {

        options.headers = {
            "Content-Type": "application/json"
        };

        options.body = JSON.stringify(body);

    }

    const response = await fetch(url, options);

    const data = response.status === 204
        ? null
        : await response.json().catch(() => null);

    if (!response.ok) {

        let message;

        if (Array.isArray(data?.details)) {

            message = data.details.join("; ");

        } else if (Array.isArray(data?.detail)) {

            message = data.detail
                .map(error => error.msg || error)
                .join("; ");

        } else {

            message = data?.detail ?? data?.error;

        }

        throw new Error(
            message || `Ошибка HTTP: ${response.status}`
        );
    }

    return data;

}


// Создание кнопки действия
function createActionButton(title, action, movieId, className) {

    const button = document.createElement("button");

    button.type = "button";
    button.textContent = title;
    button.className = className;

    button.dataset.action = action;
    button.dataset.id = movieId;

    return button;

}


// Создание карточки фильма
function createMovieCard(movie) {

    const card = document.createElement("article");
    card.className = "movie-card";

    const header = document.createElement("div");
    header.className = "movie-card-header";

    const status = document.createElement("span");
    status.className = "movie-status";

    if (movie.watched) {

        status.textContent = "Просмотрен";
        status.classList.add("watched");

    } else {

        status.textContent = "Не просмотрен";
        status.classList.add("not-watched");

    }

    header.append(status);

    const title = document.createElement("h3");
    title.textContent = movie.title;

    const details = document.createElement("p");
    details.textContent = `Год выпуска: ${movie.year}`;

    const rating = document.createElement("p");
    rating.textContent = `Оценка: ${movie.rating} / 10`;

    const actions = document.createElement("div");
    actions.className = "movie-actions";

    const editButton = createActionButton(
        "Изменить",
        "edit",
        movie.id,
        "action-button"
    );

    const watchedButton = createActionButton(
        movie.watched ? "Снять отметку" : "Отметить",
        "toggle-watched",
        movie.id,
        "action-button secondary-action"
    );

    const deleteButton = createActionButton(
        "Удалить",
        "delete",
        movie.id,
        "action-button danger-action"
    );

    actions.append(
        editButton,
        watchedButton,
        deleteButton
    );

    card.append(
        header,
        title,
        details,
        rating,
        actions
    );

    return card;

}


// Получение всех фильмов
async function loadMovies() {

    movieList.textContent = "Загрузка фильмов...";

    try {

        const movies = await apiRequest(API_URL);

        movieList.replaceChildren();

        if (movies.length === 0) {

            const message = document.createElement("p");

            message.className = "empty-state";
            message.textContent = "Коллекция пока пуста.";

            movieList.append(message);

            return;

        }

        movies.forEach(movie => {

            movieList.append(createMovieCard(movie));

        });

    } catch (error) {

        movieList.textContent = "Не удалось загрузить фильмы.";

        console.error(error);

        showStatus(error.message, true);

    }

}



// Добавление фильма — POST
const addButton = movieForm.querySelector(
    'button[type="submit"]'
);

movieForm.addEventListener("submit", async (event) => {

    event.preventDefault();

    if (addButton.disabled) return;

    const movie = {

        title: document.querySelector("#title").value.trim(),

        year: Number(
            document.querySelector("#year").value
        ),

        rating: Number(
            document.querySelector("#rating").value
        ),

        watched: document.querySelector("#watched").checked

    };

    const originalText = addButton.textContent;

    addButton.disabled = true;
    addButton.textContent = "Добавление...";

    try {

        const createdMovie = await apiRequest(
            API_URL,
            "POST",
            movie
        );

        showStatus(
            `Фильм добавлен! ID: ${createdMovie.id}`
        );

        movieForm.reset();

        await loadMovies();

    } catch (error) {

        showStatus(error.message, true);

    } finally {

        addButton.disabled = false;
        addButton.textContent = originalText;

    }

});



// Открытие окна редактирования
async function editMovie(movieId) {

    const movie = await apiRequest(
        `${API_URL}/${movieId}`
    );

    editingMovieId = movieId;

    // Заполняем форму текущими данными
    editTitle.value = movie.title;
    editYear.value = movie.year;
    editRating.value = movie.rating;
    editWatched.checked = movie.watched;

    editError.textContent = "";

    editModal.hidden = false;

    updateModalState();

    editTitle.focus();

}


// Закрытие окна редактирования
function closeEditModal() {

    if (isEditSaving) return;

    editModal.hidden = true;

    editForm.reset();

    editingMovieId = null;

    editError.textContent = "";

    updateModalState();

}


// Сохранение изменений — PUT
editForm.addEventListener("submit", async (event) => {

    event.preventDefault();

    if (editingMovieId === null || isEditSaving) {
        return;
    }

    const title = editTitle.value.trim();
    const year = Number(editYear.value);
    const rating = Number(editRating.value);

    if (!title) {

        editError.textContent =
            "Название фильма не может быть пустым.";

        return;

    }

    if (
        !Number.isInteger(year) ||
        year < 1888 ||
        year > 2100
    ) {

        editError.textContent =
            "Укажите корректный год выпуска.";

        return;

    }

    if (
        !Number.isFinite(rating) ||
        rating < 0 ||
        rating > 10
    ) {

        editError.textContent =
            "Оценка должна быть от 0 до 10.";

        return;

    }

    const updatedMovie = {

        title: title,
        year: year,
        rating: rating,
        watched: editWatched.checked

    };

    isEditSaving = true;

    saveEditButton.disabled = true;
    saveEditButton.textContent = "Сохранение...";

    editError.textContent = "";

    try {

        await apiRequest(
            `${API_URL}/${editingMovieId}`,
            "PUT",
            updatedMovie
        );

        isEditSaving = false;

        closeEditModal();

        showStatus("Фильм успешно обновлён!");

        await loadMovies();

    } catch (error) {

        editError.textContent = error.message;

    } finally {

        isEditSaving = false;

        saveEditButton.disabled = false;
        saveEditButton.textContent = "Сохранить изменения";

    }

});


// Закрытие окна редактирования
document.querySelectorAll("[data-close-edit]").forEach(button => {

    button.addEventListener("click", closeEditModal);

});

document.querySelector("#cancel-edit").addEventListener(
    "click",
    closeEditModal
);


// Изменение статуса просмотра — PATCH
async function toggleWatched(movieId) {

    const movie = await apiRequest(
        `${API_URL}/${movieId}`
    );

    await apiRequest(
        `${API_URL}/${movieId}`,
        "PATCH",
        {
            watched: !movie.watched
        }
    );

    showStatus("Статус просмотра изменён!");

    await loadMovies();

}


// Открытие окна удаления
function openDeleteModal(movieId, movieTitle) {

    deletingMovieId = movieId;

    deleteMessage.textContent =
        `Вы действительно хотите удалить фильм «${movieTitle}»?`;

    deleteError.textContent = "";

    deleteModal.hidden = false;

    updateModalState();

}


// Закрытие окна удаления
function closeDeleteModal() {

    if (isDeleteSaving) return;

    deleteModal.hidden = true;

    deletingMovieId = null;

    deleteError.textContent = "";

    updateModalState();

}


// Удаление фильма — DELETE
confirmDeleteButton.addEventListener("click", async () => {

    if (deletingMovieId === null || isDeleteSaving) {
        return;
    }

    isDeleteSaving = true;

    confirmDeleteButton.disabled = true;
    confirmDeleteButton.textContent = "Удаление...";

    deleteError.textContent = "";

    try {

        await apiRequest(
            `${API_URL}/${deletingMovieId}`,
            "DELETE"
        );

        isDeleteSaving = false;

        closeDeleteModal();

        showStatus("Фильм успешно удалён!");

        await loadMovies();

    } catch (error) {

        deleteError.textContent = error.message;

    } finally {

        isDeleteSaving = false;

        confirmDeleteButton.disabled = false;
        confirmDeleteButton.textContent = "Удалить";

    }

});


// Закрытие окна удаления
document.querySelectorAll("[data-close-delete]").forEach(button => {

    button.addEventListener("click", closeDeleteModal);

});

document.querySelector("#cancel-delete").addEventListener(
    "click",
    closeDeleteModal
);


// Обработка нажатий на кнопки карточек
movieList.addEventListener("click", async (event) => {

    const button = event.target.closest(
        "button[data-action]"
    );

    if (!button) return;

    const movieId = Number(button.dataset.id);
    const action = button.dataset.action;

    button.disabled = true;

    const originalText = button.textContent;

    if (action === "edit") {
        button.textContent = "Загрузка...";
    }

    if (action === "toggle-watched") {
        button.textContent = "Обновление...";
    }

    try {

        if (action === "edit") {

            await editMovie(movieId);

        }

        if (action === "toggle-watched") {

            await toggleWatched(movieId);

        }

        if (action === "delete") {

            const movieTitle = button
                .closest(".movie-card")
                .querySelector("h3")
                .textContent;

            openDeleteModal(movieId, movieTitle);

        }

    } catch (error) {

        showStatus(error.message, true);

    } finally {

    button.disabled = false;

    if (button.isConnected) {
        button.textContent = originalText;
    }

}

});


// Закрытие модальных окон клавишей Escape
document.addEventListener("keydown", (event) => {

    if (event.key !== "Escape") return;

    if (!editModal.hidden) {

        closeEditModal();

    } else if (!deleteModal.hidden) {

        closeDeleteModal();

    }

});


// Обновление коллекции
refreshButton.addEventListener("click", loadMovies);


// Первоначальная загрузка
loadMovies();
