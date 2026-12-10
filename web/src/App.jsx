import { useCallback, useEffect, useState } from 'react';
import { api, useData, fmtDate, fmtDateTime, money } from './api.js';

const TABS = [
  { id: 'catalog', label: 'Каталог' },
  { id: 'loans', label: 'Выдачи' },
  { id: 'readers', label: 'Читатели' },
  { id: 'stats', label: 'Отчёты' },
  { id: 'audit', label: 'Журнал аудита' },
];

export default function App() {
  const [tab, setTab] = useState('catalog');
  const [version, setVersion] = useState(0);
  const [toasts, setToasts] = useState([]);

  const notify = useCallback((text, type = 'ok') => {
    const id = Date.now() + Math.random();
    setToasts((t) => [...t, { id, text, type }]);
    setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), 6000);
  }, []);

  // Выполнить действие: показать результат или ошибку Oracle, обновить данные
  const act = useCallback(
    async (fn, okText) => {
      try {
        const result = await fn();
        notify(typeof okText === 'function' ? okText(result) : okText);
        setVersion((v) => v + 1);
        return true;
      } catch (err) {
        notify(err.message, 'error');
        return false;
      }
    },
    [notify],
  );

  const props = { version, act };

  return (
    <div className="app">
      <header className="header">
        <div className="brand">
          <span className="logo">📚</span>
          <div>
            <h1>Библиотека</h1>
            <p>Информационная система на Oracle Database</p>
          </div>
        </div>
        <DbStatus version={version} />
      </header>

      <nav className="tabs">
        {TABS.map((t) => (
          <button
            key={t.id}
            className={tab === t.id ? 'tab active' : 'tab'}
            onClick={() => setTab(t.id)}
          >
            {t.label}
          </button>
        ))}
      </nav>

      <main className="content">
        {tab === 'catalog' && <Catalog {...props} />}
        {tab === 'loans' && <Loans {...props} />}
        {tab === 'readers' && <Readers {...props} />}
        {tab === 'stats' && <Stats {...props} />}
        {tab === 'audit' && <Audit {...props} />}
      </main>

      <div className="toasts">
        {toasts.map((t) => (
          <div key={t.id} className={`toast ${t.type}`}>
            {t.text}
          </div>
        ))}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------
// Состояние подключения к БД (проверяется каждые 10 секунд)
// ---------------------------------------------------------------------
function DbStatus({ version }) {
  const [tick, setTick] = useState(0);
  useEffect(() => {
    const t = setInterval(() => setTick((x) => x + 1), 10000);
    return () => clearInterval(t);
  }, []);
  const { data, error } = useData('/api/health', `${version}-${tick}`);

  if (error) return <div className="status bad" title={error}>● Oracle недоступен</div>;
  if (!data) return <div className="status">● Подключение…</div>;
  return <div className="status good">● Oracle подключён · книг: {data.books}</div>;
}

// ---------------------------------------------------------------------
// Общие компоненты
// ---------------------------------------------------------------------
function Card({ title, actions, children }) {
  return (
    <section className="card">
      {(title || actions) && (
        <div className="card-head">
          {title && <h2>{title}</h2>}
          {actions && <div className="card-actions">{actions}</div>}
        </div>
      )}
      {children}
    </section>
  );
}

function Loader({ state, empty = 'Нет данных', children }) {
  if (state.error) return <div className="message error">{state.error}</div>;
  if (!state.data) return <div className="message">Загрузка…</div>;
  if (Array.isArray(state.data) && state.data.length === 0) return <div className="message">{empty}</div>;
  return children(state.data);
}

function Field({ label, children }) {
  return (
    <label className="field">
      <span>{label}</span>
      {children}
    </label>
  );
}

// Простое состояние формы
function useForm(initial) {
  const [values, setValues] = useState(initial);
  const bind = (name) => ({
    value: values[name],
    onChange: (e) => setValues((v) => ({ ...v, [name]: e.target.value })),
  });
  return { values, setValues, bind, reset: () => setValues(initial) };
}

// ---------------------------------------------------------------------
// Каталог
// ---------------------------------------------------------------------
function Catalog({ version, act }) {
  const [query, setQuery] = useState('');
  const [search, setSearch] = useState('');

  useEffect(() => {
    const t = setTimeout(() => setSearch(query), 300);
    return () => clearTimeout(t);
  }, [query]);

  const books = useData(`/api/books?q=${encodeURIComponent(search)}`, version);

  const remove = (b) => {
    if (!window.confirm(`Удалить книгу «${b.title}»?`)) return;
    act(() => api(`/api/books/${b.book_id}`, { method: 'DELETE' }), 'Книга удалена');
  };

  return (
    <>
      <Card
        title="Каталог книг"
        actions={
          <input
            className="search"
            placeholder="Поиск по названию или автору…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        }
      >
        <Loader state={books} empty="Ничего не найдено">
          {(rows) => (
            <table>
              <thead>
                <tr>
                  <th>Инв. №</th>
                  <th>Название</th>
                  <th>Авторы</th>
                  <th>Жанр</th>
                  <th>Год</th>
                  <th>В наличии</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((b) => (
                  <tr key={b.book_id}>
                    <td className="muted">{b.inv_number}</td>
                    <td className="strong">{b.title}</td>
                    <td>{b.authors || '—'}</td>
                    <td>{b.genre || '—'}</td>
                    <td>{b.publish_year || '—'}</td>
                    <td>
                      <span className={b.available_copies > 0 ? 'badge green' : 'badge red'}>
                        {b.available_copies} из {b.total_copies}
                      </span>
                    </td>
                    <td className="right">
                      <button className="btn small ghost" onClick={() => remove(b)}>
                        Удалить
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Loader>
      </Card>

      <div className="grid2">
        <AddBookForm version={version} act={act} />
        <AddAuthorForm act={act} />
      </div>
    </>
  );
}

function AddBookForm({ version, act }) {
  const genres = useData('/api/genres', version);
  const authors = useData('/api/authors', version);
  const form = useForm({ inv_number: '', title: '', genre_id: '', publish_year: '', total_copies: '1' });
  const [authorIds, setAuthorIds] = useState([]);

  const toggleAuthor = (id) =>
    setAuthorIds((ids) => (ids.includes(id) ? ids.filter((x) => x !== id) : [...ids, id]));

  const submit = async (e) => {
    e.preventDefault();
    const ok = await act(
      () => api('/api/books', { method: 'POST', body: { ...form.values, author_ids: authorIds } }),
      'Книга добавлена в каталог',
    );
    if (ok) {
      form.reset();
      setAuthorIds([]);
    }
  };

  return (
    <Card title="Добавить книгу">
      <form className="form" onSubmit={submit}>
        <div className="row">
          <Field label="Инвентарный номер">
            <input required placeholder="INV-0010" {...form.bind('inv_number')} />
          </Field>
          <Field label="Экземпляров">
            <input type="number" min="0" {...form.bind('total_copies')} />
          </Field>
        </div>
        <Field label="Название">
          <input required {...form.bind('title')} />
        </Field>
        <div className="row">
          <Field label="Жанр">
            <select {...form.bind('genre_id')}>
              <option value="">—</option>
              {(genres.data || []).map((g) => (
                <option key={g.genre_id} value={g.genre_id}>
                  {g.name}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Год издания">
            <input type="number" {...form.bind('publish_year')} />
          </Field>
        </div>
        <Field label="Авторы">
          <div className="checklist">
            {(authors.data || []).map((a) => (
              <label key={a.author_id} className="check">
                <input
                  type="checkbox"
                  checked={authorIds.includes(a.author_id)}
                  onChange={() => toggleAuthor(a.author_id)}
                />
                {a.full_name}
              </label>
            ))}
          </div>
        </Field>
        <button className="btn">Добавить книгу</button>
      </form>
    </Card>
  );
}

function AddAuthorForm({ act }) {
  const form = useForm({ full_name: '', birth_year: '' });

  const submit = async (e) => {
    e.preventDefault();
    const ok = await act(() => api('/api/authors', { method: 'POST', body: form.values }), 'Автор добавлен');
    if (ok) form.reset();
  };

  return (
    <Card title="Добавить автора">
      <form className="form" onSubmit={submit}>
        <Field label="ФИО">
          <input required {...form.bind('full_name')} />
        </Field>
        <Field label="Год рождения">
          <input type="number" {...form.bind('birth_year')} />
        </Field>
        <button className="btn">Добавить автора</button>
      </form>
    </Card>
  );
}

// ---------------------------------------------------------------------
// Выдачи
// ---------------------------------------------------------------------
function Loans({ version, act }) {
  const active = useData('/api/loans/active', version);
  const history = useData('/api/loans/history', version);

  const giveBack = (l) =>
    act(
      () => api(`/api/loans/${l.loan_id}/return`, { method: 'POST' }),
      (r) => (r.fine > 0 ? `Книга возвращена. Штраф за просрочку: ${money(r.fine)}` : 'Книга возвращена вовремя'),
    );

  return (
    <>
      <IssueForm version={version} act={act} />

      <Card title="Книги на руках">
        <Loader state={active} empty="Все книги в библиотеке">
          {(rows) => (
            <table>
              <thead>
                <tr>
                  <th>№</th>
                  <th>Читатель</th>
                  <th>Книга</th>
                  <th>Выдана</th>
                  <th>Вернуть до</th>
                  <th>Просрочка</th>
                  <th>Штраф</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((l) => (
                  <tr key={l.loan_id} className={l.days_overdue > 0 ? 'overdue' : ''}>
                    <td className="muted">{l.loan_id}</td>
                    <td>{l.reader}</td>
                    <td className="strong">{l.title}</td>
                    <td>{fmtDate(l.loan_date)}</td>
                    <td>{fmtDate(l.due_date)}</td>
                    <td>
                      {l.days_overdue > 0 ? (
                        <span className="badge red">{l.days_overdue} дн.</span>
                      ) : (
                        <span className="badge green">в срок</span>
                      )}
                    </td>
                    <td>{l.current_fine > 0 ? money(l.current_fine) : '—'}</td>
                    <td className="right">
                      <button className="btn small" onClick={() => giveBack(l)}>
                        Вернуть
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Loader>
      </Card>

      <Card title="История возвратов">
        <Loader state={history} empty="Возвратов пока не было">
          {(rows) => (
            <table>
              <thead>
                <tr>
                  <th>№</th>
                  <th>Читатель</th>
                  <th>Книга</th>
                  <th>Выдана</th>
                  <th>Срок</th>
                  <th>Возвращена</th>
                  <th>Штраф</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((l) => (
                  <tr key={l.loan_id}>
                    <td className="muted">{l.loan_id}</td>
                    <td>{l.reader}</td>
                    <td>{l.title}</td>
                    <td>{fmtDate(l.loan_date)}</td>
                    <td>{fmtDate(l.due_date)}</td>
                    <td>{fmtDate(l.return_date)}</td>
                    <td>{l.fine > 0 ? money(l.fine) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Loader>
      </Card>
    </>
  );
}

function IssueForm({ version, act }) {
  const readers = useData('/api/readers', version);
  const books = useData('/api/books?q=', version);
  const form = useForm({ reader_id: '', book_id: '' });

  const submit = async (e) => {
    e.preventDefault();
    const ok = await act(
      () => api('/api/loans', { method: 'POST', body: form.values }),
      (r) => `Книга выдана, номер выдачи ${r.loan_id}`,
    );
    if (ok) form.reset();
  };

  return (
    <Card title="Выдать книгу">
      <form className="form inline" onSubmit={submit}>
        <Field label="Читатель">
          <select required {...form.bind('reader_id')}>
            <option value="">Выберите читателя</option>
            {(readers.data || []).map((r) => (
              <option key={r.reader_id} value={r.reader_id}>
                {r.full_name}
                {r.status === 'BLOCKED' ? ' (заблокирован)' : ''}
                {r.on_hands > 0 ? ` · на руках: ${r.on_hands}` : ''}
              </option>
            ))}
          </select>
        </Field>
        <Field label="Книга">
          <select required {...form.bind('book_id')}>
            <option value="">Выберите книгу</option>
            {(books.data || []).map((b) => (
              <option key={b.book_id} value={b.book_id}>
                {b.title}
                {b.available_copies > 0 ? ` · свободно ${b.available_copies}` : ' · нет в наличии'}
              </option>
            ))}
          </select>
        </Field>
        <button className="btn">Выдать</button>
      </form>
    </Card>
  );
}

// ---------------------------------------------------------------------
// Читатели
// ---------------------------------------------------------------------
function Readers({ version, act }) {
  const readers = useData('/api/readers', version);

  const blockDebtors = () =>
    act(
      () => api('/api/readers/block-debtors', { method: 'POST', body: { days: 30 } }),
      (r) => (r.blocked > 0 ? `Заблокировано должников: ${r.blocked}` : 'Новых должников нет'),
    );

  const unblock = (r) =>
    act(() => api(`/api/readers/${r.reader_id}/unblock`, { method: 'POST' }), `${r.full_name} разблокирован(а)`);

  return (
    <>
      <Card
        title="Читатели"
        actions={
          <button className="btn small warn" onClick={blockDebtors}>
            Заблокировать должников (просрочка &gt; 30 дней)
          </button>
        }
      >
        <Loader state={readers} empty="Читателей пока нет">
          {(rows) => (
            <table>
              <thead>
                <tr>
                  <th>ФИО</th>
                  <th>Телефон</th>
                  <th>Email</th>
                  <th>С нами с</th>
                  <th>Статус</th>
                  <th>Всего выдач</th>
                  <th>На руках</th>
                  <th>Штрафы</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.reader_id}>
                    <td className="strong">{r.full_name}</td>
                    <td>{r.phone || '—'}</td>
                    <td>{r.email || '—'}</td>
                    <td>{fmtDate(r.reg_date)}</td>
                    <td>
                      {r.status === 'ACTIVE' ? (
                        <span className="badge green">активен</span>
                      ) : (
                        <span className="badge red">заблокирован</span>
                      )}
                    </td>
                    <td>{r.total_loans}</td>
                    <td>{r.on_hands}</td>
                    <td>{r.total_fines > 0 ? money(r.total_fines) : '—'}</td>
                    <td className="right">
                      {r.status === 'BLOCKED' && (
                        <button className="btn small ghost" onClick={() => unblock(r)}>
                          Разблокировать
                        </button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Loader>
      </Card>

      <RegisterForm act={act} />
    </>
  );
}

function RegisterForm({ act }) {
  const form = useForm({ full_name: '', phone: '', email: '' });

  const submit = async (e) => {
    e.preventDefault();
    const ok = await act(
      () => api('/api/readers', { method: 'POST', body: form.values }),
      (r) => `Читатель зарегистрирован, билет № ${r.reader_id}`,
    );
    if (ok) form.reset();
  };

  return (
    <Card title="Регистрация читателя">
      <form className="form inline" onSubmit={submit}>
        <Field label="ФИО">
          <input required {...form.bind('full_name')} />
        </Field>
        <Field label="Телефон">
          <input placeholder="+7 700 000 0000" {...form.bind('phone')} />
        </Field>
        <Field label="Email">
          <input placeholder="name@example.com" {...form.bind('email')} />
        </Field>
        <button className="btn">Зарегистрировать</button>
      </form>
    </Card>
  );
}

// ---------------------------------------------------------------------
// Отчёты
// ---------------------------------------------------------------------
function Bars({ rows, label, value }) {
  const max = Math.max(1, ...rows.map((r) => r[value]));
  return (
    <div className="bars">
      {rows.map((r, i) => (
        <div className="bar-row" key={i}>
          <span className="bar-label">{r[label]}</span>
          <span className="bar-track">
            <span className="bar-fill" style={{ width: `${(r[value] / max) * 100}%` }} />
          </span>
          <span className="bar-value">{r[value]}</span>
        </div>
      ))}
    </div>
  );
}

function Stats({ version }) {
  const stats = useData('/api/stats', version);

  return (
    <Loader state={stats}>
      {({ totals, popular, genres, months }) => (
        <>
          <div className="tiles">
            <Tile label="Книг в каталоге" value={totals.books} />
            <Tile label="Экземпляров" value={totals.copies} />
            <Tile label="Читателей" value={totals.readers} />
            <Tile label="На руках" value={totals.on_hands} />
            <Tile label="Просрочено" value={totals.overdue} warn={totals.overdue > 0} />
            <Tile label="Начислено штрафов" value={money(totals.fines)} />
          </div>

          <div className="grid2">
            <Card title="Популярность книг">
              <Bars rows={popular} label="title" value="times_loaned" />
            </Card>
            <div>
              <Card title="Книги по жанрам">
                <table>
                  <thead>
                    <tr>
                      <th>Жанр</th>
                      <th>Книг</th>
                      <th>Экземпляров</th>
                    </tr>
                  </thead>
                  <tbody>
                    {genres.map((g) => (
                      <tr key={g.genre}>
                        <td>{g.genre}</td>
                        <td>{g.books}</td>
                        <td>{g.copies}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </Card>
              <Card title="Выдачи по месяцам">
                <Bars rows={months} label="month" value="loans" />
              </Card>
            </div>
          </div>
        </>
      )}
    </Loader>
  );
}

function Tile({ label, value, warn }) {
  return (
    <div className={warn ? 'tile warn' : 'tile'}>
      <div className="tile-value">{value}</div>
      <div className="tile-label">{label}</div>
    </div>
  );
}

// ---------------------------------------------------------------------
// Журнал аудита
// ---------------------------------------------------------------------
const OP_CLASS = { INSERT: 'green', UPDATE: 'blue', DELETE: 'red' };

function Audit({ version }) {
  const log = useData('/api/audit', version);

  return (
    <Card title="Журнал аудита таблицы BOOKS">

      <Loader state={log} empty="Журнал пуст">
        {(rows) => (
          <table>
            <thead>
              <tr>
                <th>№</th>
                <th>Когда</th>
                <th>Операция</th>
                <th>ID книги</th>
                <th>Было</th>
                <th>Стало</th>
                <th>Пользователь БД</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.log_id}>
                  <td className="muted">{r.log_id}</td>
                  <td className="nowrap">{fmtDateTime(r.changed_at)}</td>
                  <td>
                    <span className={`badge ${OP_CLASS[r.operation] || ''}`}>{r.operation}</span>
                  </td>
                  <td>{r.record_id}</td>
                  <td className="mono">{r.old_value || '—'}</td>
                  <td className="mono">{r.new_value || '—'}</td>
                  <td>{r.changed_by}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Loader>
    </Card>
  );
}
