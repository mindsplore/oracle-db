// REST API библиотеки: принимает запросы от веб-интерфейса и работает с Oracle.
// Бизнес-логика (выдача, возврат, штрафы) живёт в БД, в пакете LIB_PKG.
// API только вызывает процедуры и читает представления.

const express = require('express');
const oracledb = require('oracledb');

const PORT = process.env.PORT || 3000;
const dbConfig = {
  user: process.env.DB_USER || 'lib',
  password: process.env.DB_PASSWORD || 'Library123',
  connectString: process.env.DB_CONNECT || 'localhost:1521/FREEPDB1',
  poolMin: 1,
  poolMax: 5,
};

// Строки результата - объекты { COLUMN: value }
oracledb.outFormat = oracledb.OUT_FORMAT_OBJECT;

let pool;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Oracle при первом запуске стартует несколько минут - подключаемся с повторами
async function initPool() {
  for (let attempt = 1; ; attempt++) {
    try {
      pool = await oracledb.createPool(dbConfig);
      const conn = await pool.getConnection();
      await conn.close();
      console.log('Подключено к Oracle:', dbConfig.connectString);
      return;
    } catch (err) {
      console.log(`Oracle пока недоступен (попытка ${attempt}): ${err.message}`);
      if (pool) {
        await pool.close(0).catch(() => {});
        pool = undefined;
      }
      await sleep(5000);
    }
  }
}

// Ключи колонок в нижний регистр: BOOK_ID -> book_id
const lower = (rows) =>
  rows.map((r) => Object.fromEntries(Object.entries(r).map(([k, v]) => [k.toLowerCase(), v])));

// Один запрос в отдельном соединении с автокоммитом
async function run(sql, binds = {}) {
  if (!pool) throw new Error('База данных ещё запускается, попробуйте через минуту');
  const conn = await pool.getConnection();
  try {
    return await conn.execute(sql, binds, { autoCommit: true });
  } finally {
    await conn.close();
  }
}

async function rows(sql, binds = {}) {
  const r = await run(sql, binds);
  return lower(r.rows || []);
}

// Несколько запросов в одной транзакции
async function transaction(fn) {
  if (!pool) throw new Error('База данных ещё запускается, попробуйте через минуту');
  const conn = await pool.getConnection();
  try {
    const result = await fn(conn);
    await conn.commit();
    return result;
  } catch (err) {
    await conn.rollback().catch(() => {});
    throw err;
  } finally {
    await conn.close();
  }
}

const num = (v) => (v === '' || v === null || v === undefined ? null : Number(v));
const str = (v) => (v === undefined || v === null || String(v).trim() === '' ? null : String(v).trim());

// Понятные сообщения об ошибках Oracle
const ORA_MESSAGES = {
  1: 'Такая запись уже есть (нарушена уникальность)',
  1400: 'Не заполнено обязательное поле',
  2290: 'Значение не прошло проверку (CHECK)',
  2291: 'Связанная запись не найдена',
  2292: 'Нельзя удалить: есть связанные записи',
};

function sendError(res, err) {
  const m = /ORA-(\d{5}): ([^\n]*)/.exec(err.message || '');
  if (m) {
    const code = Number(m[1]);
    // Наши ошибки из RAISE_APPLICATION_ERROR: показываем текст как есть
    if (code >= 20000 && code <= 20999) {
      return res.status(400).json({ error: m[2], code: `ORA-${m[1]}` });
    }
    if (ORA_MESSAGES[code]) {
      return res.status(400).json({ error: `${ORA_MESSAGES[code]}: ${m[2]}`, code: `ORA-${m[1]}` });
    }
  }
  console.error(err);
  res.status(500).json({ error: (err.message || String(err)).split('\n')[0] });
}

const h = (fn) => (req, res) =>
  fn(req, res)
    .then((data) => res.json(data ?? { ok: true }))
    .catch((err) => sendError(res, err));

const app = express();
app.use(express.json());

// ---------- Служебное ----------
app.get('/api/health', h(async () => {
  const [r] = await rows('SELECT COUNT(*) AS books FROM books');
  return { status: 'ok', books: r.books };
}));

// ---------- Справочники ----------
app.get('/api/genres', h(() => rows('SELECT genre_id, name FROM genres ORDER BY name')));

app.get('/api/authors', h(() =>
  rows('SELECT author_id, full_name, birth_year FROM authors ORDER BY full_name')));

app.post('/api/authors', h(async (req) => {
  const r = await run(
    `INSERT INTO authors (full_name, birth_year) VALUES (:name, :year)
     RETURNING author_id INTO :id`,
    {
      name: str(req.body.full_name),
      year: num(req.body.birth_year),
      id: { dir: oracledb.BIND_OUT, type: oracledb.NUMBER },
    });
  return { author_id: r.outBinds.id[0] };
}));

// ---------- Книги ----------
app.get('/api/books', h((req) =>
  rows(
    `SELECT * FROM v_books_full
      WHERE :q IS NULL
         OR UPPER(title)   LIKE '%' || UPPER(:q) || '%'
         OR UPPER(authors) LIKE '%' || UPPER(:q) || '%'
      ORDER BY title`,
    { q: str(req.query.q) })));

app.post('/api/books', h((req) => transaction(async (conn) => {
  const b = req.body;
  const copies = num(b.total_copies) ?? 1;
  const r = await conn.execute(
    `INSERT INTO books (inv_number, title, genre_id, publish_year, total_copies, available_copies)
     VALUES (:inv, :title, :genre, :year, :copies, :copies)
     RETURNING book_id INTO :id`,
    {
      inv: str(b.inv_number),
      title: str(b.title),
      genre: num(b.genre_id),
      year: num(b.publish_year),
      copies,
      id: { dir: oracledb.BIND_OUT, type: oracledb.NUMBER },
    });
  const bookId = r.outBinds.id[0];
  for (const authorId of b.author_ids || []) {
    await conn.execute('INSERT INTO book_authors (book_id, author_id) VALUES (:b, :a)',
      { b: bookId, a: num(authorId) });
  }
  return { book_id: bookId };
})));

app.delete('/api/books/:id', h(async (req) => {
  const r = await run('DELETE FROM books WHERE book_id = :id', { id: num(req.params.id) });
  if (!r.rowsAffected) throw new Error('Книга не найдена');
}));

// ---------- Читатели ----------
app.get('/api/readers', h(() =>
  rows(
    `SELECT s.reader_id, s.full_name, s.status, s.total_loans, s.on_hands, s.total_fines,
            r.phone, r.email, r.reg_date
       FROM v_reader_stats s
       JOIN readers r ON r.reader_id = s.reader_id
      ORDER BY s.full_name`)));

app.post('/api/readers', h(async (req) => {
  const r = await run(
    'BEGIN lib_pkg.register_reader(:name, :phone, :email, :id); END;',
    {
      name: str(req.body.full_name),
      phone: str(req.body.phone),
      email: str(req.body.email),
      id: { dir: oracledb.BIND_OUT, type: oracledb.NUMBER },
    });
  return { reader_id: r.outBinds.id };
}));

app.post('/api/readers/:id/unblock', h(async (req) => {
  await run(`UPDATE readers SET status = 'ACTIVE' WHERE reader_id = :id`, { id: num(req.params.id) });
}));

app.post('/api/readers/block-debtors', h(async (req) => {
  const countBlocked = async () =>
    (await rows(`SELECT COUNT(*) AS n FROM readers WHERE status = 'BLOCKED'`))[0].n;
  const before = await countBlocked();
  await run('BEGIN lib_pkg.block_debtors(:days); END;', { days: num(req.body?.days) ?? 30 });
  return { blocked: (await countBlocked()) - before };
}));

// ---------- Выдачи ----------
app.get('/api/loans/active', h(() =>
  rows('SELECT * FROM v_active_loans ORDER BY due_date')));

app.get('/api/loans/history', h(() =>
  rows(
    `SELECT l.loan_id, r.full_name AS reader, b.title, l.loan_date, l.due_date,
            l.return_date, l.fine
       FROM loans l
       JOIN readers r ON r.reader_id = l.reader_id
       JOIN books   b ON b.book_id   = l.book_id
      WHERE l.return_date IS NOT NULL
      ORDER BY l.return_date DESC
      FETCH FIRST 100 ROWS ONLY`)));

app.post('/api/loans', h(async (req) => {
  const r = await run(
    'BEGIN lib_pkg.issue_book(:reader, :book, :id); END;',
    {
      reader: num(req.body.reader_id),
      book: num(req.body.book_id),
      id: { dir: oracledb.BIND_OUT, type: oracledb.NUMBER },
    });
  return { loan_id: r.outBinds.id };
}));

app.post('/api/loans/:id/return', h(async (req) => {
  const id = num(req.params.id);
  await run('BEGIN lib_pkg.return_book(:id); END;', { id });
  const [loan] = await rows('SELECT fine FROM loans WHERE loan_id = :id', { id });
  return { fine: loan?.fine ?? 0 };
}));

// ---------- Отчёты ----------
app.get('/api/stats', h(async () => {
  const [totals] = await rows(
    `SELECT (SELECT COUNT(*) FROM books)                                AS books,
            (SELECT NVL(SUM(total_copies), 0) FROM books)               AS copies,
            (SELECT COUNT(*) FROM readers)                              AS readers,
            (SELECT COUNT(*) FROM loans WHERE return_date IS NULL)      AS on_hands,
            (SELECT COUNT(*) FROM v_overdue)                            AS overdue,
            (SELECT NVL(SUM(fine), 0) FROM loans)                       AS fines
       FROM dual`);
  const popular = await rows('SELECT * FROM v_popular_books ORDER BY rating, title');
  const genres = await rows(
    `SELECT g.name AS genre, COUNT(b.book_id) AS books, NVL(SUM(b.total_copies), 0) AS copies
       FROM genres g
       LEFT JOIN books b ON b.genre_id = g.genre_id
      GROUP BY g.name
      ORDER BY books DESC, g.name`);
  const months = await rows(
    `SELECT TO_CHAR(loan_date, 'YYYY-MM') AS month, COUNT(*) AS loans
       FROM loans
      GROUP BY TO_CHAR(loan_date, 'YYYY-MM')
      ORDER BY month`);
  return { totals, popular, genres, months };
}));

app.get('/api/audit', h(() =>
  rows(
    `SELECT log_id, table_name, operation, record_id, old_value, new_value,
            changed_by, changed_at
       FROM audit_log
      ORDER BY log_id DESC
      FETCH FIRST 100 ROWS ONLY`)));

app.listen(PORT, () => console.log(`API слушает порт ${PORT}`));
initPool();
