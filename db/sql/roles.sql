-- =====================================================================
--  Роли и права для проекта «Библиотека»
--  Выполнять от SYSTEM, подключившись к FREEPDB1:
--    localhost:1521/FREEPDB1, пользователь SYSTEM, пароль из docker-compose.yml
-- =====================================================================
-- библиотекарь: работает через пакет и видит всё
CREATE ROLE lib_librarian;
-- читатель: только смотрит каталог
CREATE ROLE lib_reader;

GRANT SELECT ON lib.v_books_full   TO lib_librarian;
GRANT SELECT ON lib.v_active_loans TO lib_librarian;
GRANT SELECT ON lib.v_overdue      TO lib_librarian;
GRANT SELECT ON lib.v_reader_stats TO lib_librarian;
GRANT SELECT, INSERT, UPDATE ON lib.books   TO lib_librarian;
GRANT SELECT, INSERT, UPDATE ON lib.readers TO lib_librarian;
GRANT EXECUTE ON lib.lib_pkg TO lib_librarian;

GRANT SELECT ON lib.v_books_full TO lib_reader;

CREATE USER librarian1 IDENTIFIED BY "ChangeMe_123";
GRANT CREATE SESSION, lib_librarian TO librarian1;

CREATE USER reader1 IDENTIFIED BY "ChangeMe_123";
GRANT CREATE SESSION, lib_reader TO reader1;

-- Проверка: под reader1 запрос к lib.v_books_full работает,
-- а к lib.readers - ошибка ORA-00942 / ORA-01031.
