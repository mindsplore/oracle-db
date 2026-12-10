#!/bin/bash
# Выполняется контейнером Oracle один раз, при первом создании базы.
# 1) От SYS создаём пользователя-владельца схемы и выдаём ему права.
# 2) Подключаемся этим пользователем и запускаем скрипт схемы.

# Кириллица в скриптах - UTF-8
export NLS_LANG=AMERICAN_AMERICA.AL32UTF8

LIB_USER="${LIB_USER:-lib}"
LIB_PASSWORD="${LIB_PASSWORD:-Library123}"

echo ">>> Создаю пользователя ${LIB_USER} в FREEPDB1"
sqlplus -s / as sysdba <<EOF
ALTER SESSION SET CONTAINER = FREEPDB1;
CREATE USER ${LIB_USER} IDENTIFIED BY "${LIB_PASSWORD}"
  DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE PROCEDURE,
      CREATE TRIGGER, CREATE SEQUENCE, CREATE JOB TO ${LIB_USER};
EXIT
EOF

echo ">>> Создаю схему библиотеки"
sqlplus -s "${LIB_USER}/${LIB_PASSWORD}@//localhost:1521/FREEPDB1" <<EOF
@/opt/library/library_schema.sql
SHOW ERRORS
EXIT
EOF

echo ">>> Схема библиотеки готова"
