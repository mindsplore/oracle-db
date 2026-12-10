-- =====================================================================
--  Демонстрационные запросы для проекта «Библиотека»
--  Запускать в SQL Developer от пользователя LIB (F5 - Run Script).
--  Внимание: скрипт меняет данные (выдаёт и возвращает книги,
--  блокирует должника). Чтобы вернуть исходное состояние,
--  перезапустите library_schema.sql.
-- =====================================================================

SET SERVEROUTPUT ON;


-- 9.1 Каталог книг с авторами и наличием
SELECT * FROM v_books_full ORDER BY title;

-- 9.2 Регистрация читателя и выдача книги
DECLARE
  v_reader readers.reader_id%TYPE;
  v_loan   loans.loan_id%TYPE;
BEGIN
  lib_pkg.register_reader('Ержан Касымов', '+7 700 000 0006', 'yerzhan@example.com', v_reader);
  lib_pkg.issue_book(v_reader, 6, v_loan);   -- «1984»
  COMMIT;
END;
/

-- Доступных экземпляров «1984» стало на один меньше (сработал триггер)
SELECT title, available_copies, total_copies FROM books WHERE book_id = 6;

-- 9.3 Ошибка: все экземпляры «Мастера и Маргариты» на руках
DECLARE
  v_loan loans.loan_id%TYPE;
BEGIN
  lib_pkg.issue_book(1, 5, v_loan);
EXCEPTION
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Ошибка: ' || SQLERRM);
END;
/

-- 9.4 Ошибка: у Ирины Ким есть просроченная книга
DECLARE
  v_loan loans.loan_id%TYPE;
BEGIN
  lib_pkg.issue_book(3, 2, v_loan);
EXCEPTION
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Ошибка: ' || SQLERRM);
END;
/

-- 9.5 Просроченные книги и текущие штрафы
SELECT reader, title, due_date, days_overdue, current_fine
  FROM v_overdue
 ORDER BY days_overdue DESC;

-- 9.6 Возврат просроченной книги со штрафом
DECLARE
  v_loan loans.loan_id%TYPE;
BEGIN
  SELECT loan_id INTO v_loan
    FROM loans
   WHERE reader_id = 3 AND return_date IS NULL;

  lib_pkg.return_book(v_loan);
  COMMIT;
END;
/

-- 9.7 Блокировка должников (то же делает ночное задание)
BEGIN
  lib_pkg.block_debtors(30);
  COMMIT;
END;
/

-- Тимур Жуков теперь заблокирован
SELECT reader_id, full_name, status FROM readers ORDER BY reader_id;

-- 9.8 Статистика по читателям
SELECT * FROM v_reader_stats ORDER BY total_loans DESC;

-- 9.9 Рейтинг популярности книг
SELECT * FROM v_popular_books ORDER BY rating, title;

-- 9.10 Журнал аудита: все изменения книг, включая сделанные триггерами
SELECT log_id, operation, record_id, old_value, new_value, changed_by,
       TO_CHAR(changed_at, 'DD.MM.YYYY HH24:MI:SS') AS changed_at
  FROM audit_log
 ORDER BY log_id;

-- 9.11 Дополнительные запросы

-- Количество книг и экземпляров по жанрам
SELECT g.name AS genre,
       COUNT(b.book_id)        AS books,
       NVL(SUM(b.total_copies), 0) AS copies
  FROM genres g
  LEFT JOIN books b ON b.genre_id = g.genre_id
 GROUP BY g.name
 ORDER BY books DESC;

-- Читатели, которые ни разу не брали книги
SELECT r.full_name, r.reg_date
  FROM readers r
 WHERE NOT EXISTS (SELECT 1 FROM loans l WHERE l.reader_id = r.reader_id);

-- Авторы, у которых в библиотеке больше одной книги
SELECT a.full_name, COUNT(*) AS books
  FROM authors a
  JOIN book_authors ba ON ba.author_id = a.author_id
 GROUP BY a.full_name
HAVING COUNT(*) > 1;

-- Поиск книги без учёта регистра (использует индекс IDX_BOOKS_TITLE_UP)
SELECT * FROM v_books_full WHERE UPPER(title) LIKE UPPER('%мастер%');

-- Выдачи по месяцам
SELECT TO_CHAR(loan_date, 'YYYY-MM') AS month, COUNT(*) AS loans
  FROM loans
 GROUP BY TO_CHAR(loan_date, 'YYYY-MM')
 ORDER BY month;

-- =====================================================================
-- Конец скрипта
-- =====================================================================
