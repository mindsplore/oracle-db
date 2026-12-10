import { useEffect, useState } from 'react';

// Запрос к API. Ошибки Oracle приходят как { error, code } и превращаются в исключение.
export async function api(path, { method = 'GET', body } = {}) {
  const res = await fetch(path, {
    method,
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  });
  let data = null;
  try {
    data = await res.json();
  } catch {
    // пустой ответ или не JSON
  }
  if (!res.ok) {
    const text = data?.error || `Ошибка сервера (${res.status})`;
    throw new Error(data?.code ? `${text} [${data.code}]` : text);
  }
  return data;
}

// Загрузка данных; перезагружается, когда меняется version
export function useData(path, version) {
  const [state, setState] = useState({ data: null, error: null, loading: true });

  useEffect(() => {
    let alive = true;
    setState((s) => ({ ...s, loading: true }));
    api(path)
      .then((data) => alive && setState({ data, error: null, loading: false }))
      .catch((err) => alive && setState({ data: null, error: err.message, loading: false }));
    return () => {
      alive = false;
    };
  }, [path, version]);

  return state;
}

export const fmtDate = (d) => (d ? new Date(d).toLocaleDateString('ru-RU') : '—');
export const fmtDateTime = (d) => (d ? new Date(d).toLocaleString('ru-RU') : '—');
export const money = (n) => `${Number(n || 0).toLocaleString('ru-RU')} ₸`;
