-- =====================================================================
--  Проект: Информационная система «Библиотека»
--  Схема БД: таблицы, индексы, пакет, триггеры, представления, данные.
--
--  В Docker выполняется автоматически при первом запуске контейнера
--  (см. db/init/01_create_schema.sh).
--  Вручную: подключиться пользователем LIB и запустить как скрипт (F5).
--  Скрипт можно запускать повторно: он удаляет старые объекты.
-- =====================================================================

SET SQLBLANKLINES ON
SET DEFINE OFF
SET SERVEROUTPUT ON

-- Длина VARCHAR2 в символах, а не в байтах (важно для кириллицы)
ALTER SESSION SET NLS_LENGTH_SEMANTICS = CHAR;

-- =====================================================================
-- 0. УДАЛЕНИЕ СТАРЫХ ОБЪЕКТОВ
-- =====================================================================
BEGIN
  DBMS_SCHEDULER.DROP_JOB('JOB_BLOCK_DEBTORS');
EXCEPTION
  WHEN OTHERS THEN NULL;  -- задания нет или нет прав - пропускаем
END;
/

BEGIN
  FOR t IN (SELECT table_name
              FROM user_tables
             WHERE table_name IN ('AUDIT_LOG', 'LOANS', 'BOOK_AUTHORS',
                                  'BOOKS', 'AUTHORS', 'GENRES', 'READERS'))
  LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS PURGE';
  END LOOP;
END;
/

-- =====================================================================
-- 1. ТАБЛИЦЫ
-- =====================================================================

-- Жанры
CREATE TABLE genres (
  genre_id   NUMBER GENERATED AS IDENTITY,
  name       VARCHAR2(50) NOT NULL,
  CONSTRAINT pk_genres      PRIMARY KEY (genre_id),
  CONSTRAINT uq_genres_name UNIQUE (name)
);

-- Авторы
CREATE TABLE authors (
  author_id  NUMBER GENERATED AS IDENTITY,
  full_name  VARCHAR2(100) NOT NULL,
  birth_year NUMBER(4),
  CONSTRAINT pk_authors       PRIMARY KEY (author_id),
  CONSTRAINT chk_authors_year CHECK (birth_year BETWEEN 1000 AND 2100)
);

-- Книги (одна строка = одно издание, у него может быть несколько экземпляров)
CREATE TABLE books (
  book_id          NUMBER GENERATED AS IDENTITY,
  inv_number       VARCHAR2(20)  NOT NULL,
  title            VARCHAR2(200) NOT NULL,
  genre_id         NUMBER,
  publish_year     NUMBER(4),
  total_copies     NUMBER DEFAULT 1 NOT NULL,
  available_copies NUMBER DEFAULT 1 NOT NULL,
  CONSTRAINT pk_books        PRIMARY KEY (book_id),
  CONSTRAINT uq_books_inv    UNIQUE (inv_number),
  CONSTRAINT fk_books_genre  FOREIGN KEY (genre_id) REFERENCES genres (genre_id),
  CONSTRAINT chk_books_year  CHECK (publish_year BETWEEN 1000 AND 2100),
  CONSTRAINT chk_books_total CHECK (total_copies >= 0),
  CONSTRAINT chk_books_avail CHECK (available_copies BETWEEN 0 AND total_copies)
);

-- Связь «многие ко многим»: у книги может быть несколько авторов
CREATE TABLE book_authors (
  book_id   NUMBER NOT NULL,
  author_id NUMBER NOT NULL,
  CONSTRAINT pk_book_authors PRIMARY KEY (book_id, author_id),
  CONSTRAINT fk_ba_book   FOREIGN KEY (book_id)   REFERENCES books (book_id) ON DELETE CASCADE,
  CONSTRAINT fk_ba_author FOREIGN KEY (author_id) REFERENCES authors (author_id)
);

-- Читатели
CREATE TABLE readers (
  reader_id NUMBER GENERATED AS IDENTITY,
  full_name VARCHAR2(100) NOT NULL,
  phone     VARCHAR2(20),
  email     VARCHAR2(100),
  reg_date  DATE DEFAULT SYSDATE NOT NULL,
  status    VARCHAR2(10) DEFAULT 'ACTIVE' NOT NULL,
  CONSTRAINT pk_readers        PRIMARY KEY (reader_id),
  CONSTRAINT uq_readers_phone  UNIQUE (phone),
  CONSTRAINT uq_readers_email  UNIQUE (email),
  CONSTRAINT chk_readers_email CHECK (email LIKE '%_@_%._%'),
  CONSTRAINT chk_readers_stat  CHECK (status IN ('ACTIVE', 'BLOCKED'))
);

-- Выдачи книг
CREATE TABLE loans (
  loan_id     NUMBER GENERATED AS IDENTITY,
  book_id     NUMBER NOT NULL,
  reader_id   NUMBER NOT NULL,
  loan_date   DATE DEFAULT SYSDATE NOT NULL,
  due_date    DATE NOT NULL,          -- заполняется триггером
  return_date DATE,                   -- NULL = книга на руках
  fine        NUMBER(10, 2) DEFAULT 0 NOT NULL,
  CONSTRAINT pk_loans        PRIMARY KEY (loan_id),
  CONSTRAINT fk_loans_book   FOREIGN KEY (book_id)   REFERENCES books (book_id),
  CONSTRAINT fk_loans_reader FOREIGN KEY (reader_id) REFERENCES readers (reader_id),
  CONSTRAINT chk_loans_due   CHECK (due_date >= loan_date),
  CONSTRAINT chk_loans_ret   CHECK (return_date IS NULL OR return_date >= loan_date),
  CONSTRAINT chk_loans_fine  CHECK (fine >= 0)
);

-- Журнал аудита: кто, когда и что изменил в таблице книг
CREATE TABLE audit_log (
  log_id     NUMBER GENERATED AS IDENTITY,
  table_name VARCHAR2(30) NOT NULL,
  operation  VARCHAR2(10) NOT NULL,
  record_id  NUMBER,
  old_value  VARCHAR2(4000),
  new_value  VARCHAR2(4000),
  changed_by VARCHAR2(128) DEFAULT USER NOT NULL,
  changed_at TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
  CONSTRAINT pk_audit_log PRIMARY KEY (log_id)
);

COMMENT ON TABLE genres       IS 'Справочник жанров';
COMMENT ON TABLE authors      IS 'Авторы книг';
COMMENT ON TABLE books        IS 'Каталог книг с количеством экземпляров';
COMMENT ON TABLE book_authors IS 'Связь книг и авторов (многие ко многим)';
COMMENT ON TABLE readers      IS 'Читатели библиотеки';
COMMENT ON TABLE loans        IS 'Выдачи книг читателям';
COMMENT ON TABLE audit_log    IS 'Журнал изменений таблицы BOOKS';
COMMENT ON COLUMN loans.return_date IS 'Дата возврата; NULL - книга у читателя';

-- =====================================================================
-- 2. ИНДЕКСЫ
-- (на первичные и уникальные ключи Oracle создаёт индексы сам)
-- =====================================================================
CREATE INDEX idx_books_genre     ON books (genre_id);
-- функциональный индекс: поиск по названию без учёта регистра
CREATE INDEX idx_books_title_up  ON books (UPPER(title));
CREATE INDEX idx_ba_author       ON book_authors (author_id);
CREATE INDEX idx_loans_book      ON loans (book_id);
CREATE INDEX idx_loans_reader    ON loans (reader_id, return_date);
CREATE INDEX idx_readers_name    ON readers (full_name);

-- =====================================================================
-- 3. ПАКЕТ С БИЗНЕС-ЛОГИКОЙ
-- =====================================================================
CREATE OR REPLACE PACKAGE lib_pkg AS
  c_loan_days    CONSTANT NUMBER := 14;  -- срок выдачи, дней
  c_fine_per_day CONSTANT NUMBER := 50;  -- штраф за день просрочки
  c_max_books    CONSTANT NUMBER := 5;   -- максимум книг на руках

  -- Штраф по выдаче на текущий момент (или на дату возврата)
  FUNCTION calc_fine (p_loan_id IN loans.loan_id%TYPE) RETURN NUMBER;

  -- Регистрация нового читателя
  PROCEDURE register_reader (p_full_name IN  readers.full_name%TYPE,
                             p_phone     IN  readers.phone%TYPE,
                             p_email     IN  readers.email%TYPE,
                             p_reader_id OUT readers.reader_id%TYPE);

  -- Выдача книги с проверкой всех правил
  PROCEDURE issue_book (p_reader_id IN  readers.reader_id%TYPE,
                        p_book_id   IN  books.book_id%TYPE,
                        p_loan_id   OUT loans.loan_id%TYPE);

  -- Возврат книги с расчётом штрафа
  PROCEDURE return_book (p_loan_id IN loans.loan_id%TYPE);

  -- Блокировка читателей, просрочивших возврат больше чем на p_days дней
  PROCEDURE block_debtors (p_days IN NUMBER DEFAULT 30);
END lib_pkg;
/

CREATE OR REPLACE PACKAGE BODY lib_pkg AS

  FUNCTION calc_fine (p_loan_id IN loans.loan_id%TYPE) RETURN NUMBER IS
    v_due  loans.due_date%TYPE;
    v_ret  loans.return_date%TYPE;
    v_days NUMBER;
  BEGIN
    SELECT due_date, return_date
      INTO v_due, v_ret
      FROM loans
     WHERE loan_id = p_loan_id;

    v_days := TRUNC(NVL(v_ret, SYSDATE)) - TRUNC(v_due);
    RETURN GREATEST(v_days, 0) * c_fine_per_day;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RETURN NULL;
  END calc_fine;


  PROCEDURE register_reader (p_full_name IN  readers.full_name%TYPE,
                             p_phone     IN  readers.phone%TYPE,
                             p_email     IN  readers.email%TYPE,
                             p_reader_id OUT readers.reader_id%TYPE) IS
  BEGIN
    INSERT INTO readers (full_name, phone, email)
    VALUES (p_full_name, p_phone, p_email)
    RETURNING reader_id INTO p_reader_id;

    DBMS_OUTPUT.PUT_LINE('Зарегистрирован читатель #' || p_reader_id || ': ' || p_full_name);
  EXCEPTION
    WHEN DUP_VAL_ON_INDEX THEN
      RAISE_APPLICATION_ERROR(-20007, 'Читатель с таким телефоном или email уже есть');
  END register_reader;


  PROCEDURE issue_book (p_reader_id IN  readers.reader_id%TYPE,
                        p_book_id   IN  books.book_id%TYPE,
                        p_loan_id   OUT loans.loan_id%TYPE) IS
    v_status  readers.status%TYPE;
    v_active  NUMBER;
    v_overdue NUMBER;
  BEGIN
    -- 1) Читатель существует и не заблокирован
    BEGIN
      SELECT status INTO v_status FROM readers WHERE reader_id = p_reader_id;
    EXCEPTION
      WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20002, 'Читатель #' || p_reader_id || ' не найден');
    END;

    IF v_status = 'BLOCKED' THEN
      RAISE_APPLICATION_ERROR(-20003, 'Читатель заблокирован');
    END IF;

    -- 2) Нет просрочек и не превышен лимит
    SELECT COUNT(*),
           COUNT(CASE WHEN due_date < SYSDATE THEN 1 END)
      INTO v_active, v_overdue
      FROM loans
     WHERE reader_id = p_reader_id
       AND return_date IS NULL;

    IF v_overdue > 0 THEN
      RAISE_APPLICATION_ERROR(-20005, 'У читателя есть просроченные книги (' || v_overdue || ')');
    END IF;

    IF v_active >= c_max_books THEN
      RAISE_APPLICATION_ERROR(-20004, 'Превышен лимит: на руках уже ' || v_active || ' книг');
    END IF;

    -- 3) Выдача. Наличие экземпляра проверяет и списывает триггер TRG_LOANS_BI
    INSERT INTO loans (book_id, reader_id)
    VALUES (p_book_id, p_reader_id)
    RETURNING loan_id INTO p_loan_id;

    DBMS_OUTPUT.PUT_LINE('Книга #' || p_book_id || ' выдана читателю #' || p_reader_id
                         || ', выдача #' || p_loan_id);
  END issue_book;


  PROCEDURE return_book (p_loan_id IN loans.loan_id%TYPE) IS
    v_ret  loans.return_date%TYPE;
    v_fine NUMBER;
  BEGIN
    BEGIN
      SELECT return_date INTO v_ret
        FROM loans
       WHERE loan_id = p_loan_id
         FOR UPDATE;
    EXCEPTION
      WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20009, 'Выдача #' || p_loan_id || ' не найдена');
    END;

    IF v_ret IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20006, 'Книга по выдаче #' || p_loan_id || ' уже возвращена');
    END IF;

    v_fine := calc_fine(p_loan_id);

    -- Экземпляр возвращается в фонд триггером TRG_LOANS_AU
    UPDATE loans
       SET return_date = SYSDATE,
           fine        = v_fine
     WHERE loan_id = p_loan_id;

    DBMS_OUTPUT.PUT_LINE('Выдача #' || p_loan_id || ' закрыта. Штраф: ' || v_fine);
  END return_book;


  PROCEDURE block_debtors (p_days IN NUMBER DEFAULT 30) IS
  BEGIN
    UPDATE readers r
       SET status = 'BLOCKED'
     WHERE status = 'ACTIVE'
       AND EXISTS (SELECT 1
                     FROM loans l
                    WHERE l.reader_id = r.reader_id
                      AND l.return_date IS NULL
                      AND l.due_date < SYSDATE - p_days);

    DBMS_OUTPUT.PUT_LINE('Заблокировано читателей: ' || SQL%ROWCOUNT);
  END block_debtors;

END lib_pkg;
/

-- =====================================================================
-- 4. ТРИГГЕРЫ
-- =====================================================================

-- При выдаче: ставим срок возврата, проверяем наличие, списываем экземпляр
CREATE OR REPLACE TRIGGER trg_loans_bi
BEFORE INSERT ON loans
FOR EACH ROW
DECLARE
  v_available books.available_copies%TYPE;
BEGIN
  :NEW.loan_date := NVL(:NEW.loan_date, SYSDATE);

  IF :NEW.due_date IS NULL THEN
    :NEW.due_date := :NEW.loan_date + lib_pkg.c_loan_days;
  END IF;

  -- Уже закрытые (исторические) выдачи экземпляры не списывают
  IF :NEW.return_date IS NULL THEN
    BEGIN
      SELECT available_copies INTO v_available
        FROM books
       WHERE book_id = :NEW.book_id
         FOR UPDATE;
    EXCEPTION
      WHEN NO_DATA_FOUND THEN
        RAISE_APPLICATION_ERROR(-20008, 'Книга #' || :NEW.book_id || ' не найдена');
    END;

    IF v_available = 0 THEN
      RAISE_APPLICATION_ERROR(-20001, 'Нет свободных экземпляров книги #' || :NEW.book_id);
    END IF;

    UPDATE books
       SET available_copies = available_copies - 1
     WHERE book_id = :NEW.book_id;
  END IF;
END;
/

-- При возврате: экземпляр снова доступен
CREATE OR REPLACE TRIGGER trg_loans_au
AFTER UPDATE OF return_date ON loans
FOR EACH ROW
WHEN (OLD.return_date IS NULL AND NEW.return_date IS NOT NULL)
BEGIN
  UPDATE books
     SET available_copies = available_copies + 1
   WHERE book_id = :NEW.book_id;
END;
/

-- Аудит всех изменений в таблице книг
CREATE OR REPLACE TRIGGER trg_books_audit
AFTER INSERT OR UPDATE OR DELETE ON books
FOR EACH ROW
DECLARE
  v_op  VARCHAR2(10);
  v_old VARCHAR2(4000);
  v_new VARCHAR2(4000);
BEGIN
  IF INSERTING THEN
    v_op := 'INSERT';
  ELSIF UPDATING THEN
    v_op := 'UPDATE';
  ELSE
    v_op := 'DELETE';
  END IF;

  IF NOT INSERTING THEN
    v_old := 'title=' || :OLD.title || '; available=' || :OLD.available_copies
             || '/' || :OLD.total_copies;
  END IF;

  IF NOT DELETING THEN
    v_new := 'title=' || :NEW.title || '; available=' || :NEW.available_copies
             || '/' || :NEW.total_copies;
  END IF;

  INSERT INTO audit_log (table_name, operation, record_id, old_value, new_value)
  VALUES ('BOOKS', v_op, NVL(:NEW.book_id, :OLD.book_id), v_old, v_new);
END;
/

-- =====================================================================
-- 5. ПРЕДСТАВЛЕНИЯ
-- =====================================================================

-- Полный каталог: книга, жанр, все авторы одной строкой
CREATE OR REPLACE VIEW v_books_full AS
SELECT b.book_id,
       b.inv_number,
       b.title,
       g.name AS genre,
       LISTAGG(a.full_name, ', ') WITHIN GROUP (ORDER BY a.full_name) AS authors,
       b.publish_year,
       b.total_copies,
       b.available_copies
  FROM books b
  LEFT JOIN genres       g  ON g.genre_id  = b.genre_id
  LEFT JOIN book_authors ba ON ba.book_id  = b.book_id
  LEFT JOIN authors      a  ON a.author_id = ba.author_id
 GROUP BY b.book_id, b.inv_number, b.title, g.name,
          b.publish_year, b.total_copies, b.available_copies;

-- Книги на руках с текущим штрафом
CREATE OR REPLACE VIEW v_active_loans AS
SELECT l.loan_id,
       r.reader_id,
       r.full_name AS reader,
       b.book_id,
       b.title,
       l.loan_date,
       l.due_date,
       GREATEST(TRUNC(SYSDATE) - TRUNC(l.due_date), 0) AS days_overdue,
       lib_pkg.calc_fine(l.loan_id)                    AS current_fine
  FROM loans   l
  JOIN readers r ON r.reader_id = l.reader_id
  JOIN books   b ON b.book_id   = l.book_id
 WHERE l.return_date IS NULL;

-- Только просроченные
CREATE OR REPLACE VIEW v_overdue AS
SELECT *
  FROM v_active_loans
 WHERE days_overdue > 0;

-- Статистика по читателям
CREATE OR REPLACE VIEW v_reader_stats AS
SELECT r.reader_id,
       r.full_name,
       r.status,
       COUNT(l.loan_id)                                       AS total_loans,
       COUNT(CASE WHEN l.loan_id IS NOT NULL
                   AND l.return_date IS NULL THEN 1 END)      AS on_hands,
       NVL(SUM(l.fine), 0)                                    AS total_fines
  FROM readers r
  LEFT JOIN loans l ON l.reader_id = r.reader_id
 GROUP BY r.reader_id, r.full_name, r.status;

-- Рейтинг популярности книг (аналитическая функция)
CREATE OR REPLACE VIEW v_popular_books AS
SELECT b.book_id,
       b.title,
       COUNT(l.loan_id)                                 AS times_loaned,
       DENSE_RANK() OVER (ORDER BY COUNT(l.loan_id) DESC) AS rating
  FROM books b
  LEFT JOIN loans l ON l.book_id = b.book_id
 GROUP BY b.book_id, b.title;

-- =====================================================================
-- 6. ТЕСТОВЫЕ ДАННЫЕ
-- (таблицы только что созданы, поэтому ID начинаются с 1 по порядку)
-- =====================================================================

-- Жанры: 1..5
INSERT INTO genres (name) VALUES ('Роман');
INSERT INTO genres (name) VALUES ('Поэзия');
INSERT INTO genres (name) VALUES ('Философия');
INSERT INTO genres (name) VALUES ('Антиутопия');
INSERT INTO genres (name) VALUES ('Сатира');

-- Авторы: 1..9
INSERT INTO authors (full_name, birth_year) VALUES ('Абай Кунанбаев',     1845);
INSERT INTO authors (full_name, birth_year) VALUES ('Мухтар Ауэзов',      1897);
INSERT INTO authors (full_name, birth_year) VALUES ('Лев Толстой',        1828);
INSERT INTO authors (full_name, birth_year) VALUES ('Фёдор Достоевский',  1821);
INSERT INTO authors (full_name, birth_year) VALUES ('Михаил Булгаков',    1891);
INSERT INTO authors (full_name, birth_year) VALUES ('Джордж Оруэлл',      1903);
INSERT INTO authors (full_name, birth_year) VALUES ('Александр Пушкин',   1799);
INSERT INTO authors (full_name, birth_year) VALUES ('Илья Ильф',          1897);
INSERT INTO authors (full_name, birth_year) VALUES ('Евгений Петров',     1903);

-- Книги: 1..9
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0001', 'Путь Абая',               1, 1956, 3, 3);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0002', 'Слова назидания',         3, NULL, 2, 2);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0003', 'Война и мир',             1, 1869, 2, 2);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0004', 'Преступление и наказание', 1, 1866, 3, 3);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0005', 'Мастер и Маргарита',      1, 1967, 1, 1);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0006', '1984',                    4, 1949, 2, 2);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0007', 'Евгений Онегин',          2, 1833, 2, 2);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0008', 'Двенадцать стульев',      5, 1928, 2, 2);
INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
VALUES ('INV-0009', 'Братья Карамазовы',       1, 1880, 1, 1);

-- Книга - автор (у «Двенадцати стульев» два автора)
INSERT INTO book_authors VALUES (1, 2);
INSERT INTO book_authors VALUES (2, 1);
INSERT INTO book_authors VALUES (3, 3);
INSERT INTO book_authors VALUES (4, 4);
INSERT INTO book_authors VALUES (5, 5);
INSERT INTO book_authors VALUES (6, 6);
INSERT INTO book_authors VALUES (7, 7);
INSERT INTO book_authors VALUES (8, 8);
INSERT INTO book_authors VALUES (8, 9);
INSERT INTO book_authors VALUES (9, 4);

-- Читатели: 1..5 (вымышленные)
INSERT INTO readers (full_name, phone, email, reg_date)
VALUES ('Алия Серикова',   '+7 700 000 0001', 'aliya@example.com',  SYSDATE - 120);
INSERT INTO readers (full_name, phone, email, reg_date)
VALUES ('Данияр Ахметов',  '+7 700 000 0002', 'daniyar@example.com', SYSDATE - 100);
INSERT INTO readers (full_name, phone, email, reg_date)
VALUES ('Ирина Ким',       '+7 700 000 0003', 'irina@example.com',   SYSDATE - 90);
INSERT INTO readers (full_name, phone, email, reg_date)
VALUES ('Тимур Жуков',     '+7 700 000 0004', 'timur@example.com',   SYSDATE - 80);
INSERT INTO readers (full_name, phone, email, reg_date)
VALUES ('Мадина Оспанова', '+7 700 000 0005', 'madina@example.com',  SYSDATE - 10);

-- Выдачи (даты относительно сегодняшнего дня, срок возврата ставит триггер)
-- Уже возвращённые:
INSERT INTO loans (book_id, reader_id, loan_date, return_date)       -- #1
VALUES (3, 1, SYSDATE - 60, SYSDATE - 50);
INSERT INTO loans (book_id, reader_id, loan_date, return_date, fine) -- #2 вернули с опозданием
VALUES (4, 2, SYSDATE - 45, SYSDATE - 25, 300);
INSERT INTO loans (book_id, reader_id, loan_date, return_date)       -- #3
VALUES (3, 3, SYSDATE - 40, SYSDATE - 30);
INSERT INTO loans (book_id, reader_id, loan_date, return_date)       -- #4
VALUES (5, 1, SYSDATE - 30, SYSDATE - 20);
-- На руках:
INSERT INTO loans (book_id, reader_id, loan_date)                    -- #5 последний экземпляр
VALUES (5, 2, SYSDATE - 5);
INSERT INTO loans (book_id, reader_id, loan_date)                    -- #6 просрочка ~6 дней
VALUES (1, 3, SYSDATE - 20);
INSERT INTO loans (book_id, reader_id, loan_date)                    -- #7 просрочка ~36 дней
VALUES (4, 4, SYSDATE - 50);
INSERT INTO loans (book_id, reader_id, loan_date)                    -- #8
VALUES (8, 1, SYSDATE - 3);

COMMIT;

-- =====================================================================
-- 7. ФОНОВОЕ ЗАДАНИЕ: каждую ночь блокировать злостных должников
-- (нужна привилегия CREATE JOB; если её нет, будет просто сообщение)
-- =====================================================================
BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'JOB_BLOCK_DEBTORS',
    job_type        => 'PLSQL_BLOCK',
    job_action      => 'BEGIN lib_pkg.block_debtors(30); COMMIT; END;',
    start_date      => SYSTIMESTAMP,
    repeat_interval => 'FREQ=DAILY; BYHOUR=3; BYMINUTE=0',
    enabled         => TRUE,
    comments        => 'Ежедневная блокировка читателей с просрочкой более 30 дней');
  DBMS_OUTPUT.PUT_LINE('Задание JOB_BLOCK_DEBTORS создано');
EXCEPTION
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Задание не создано: ' || SQLERRM);
END;
/

-- =====================================================================
-- Конец скрипта схемы
-- =====================================================================
