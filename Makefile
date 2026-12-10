# =====================================================================
#  Управление проектом «Библиотека»
#  Список команд: make  (или make help)
# =====================================================================

DB_USER      ?= lib
DB_PASSWORD  ?= Library123
SYS_PASSWORD ?= Oracle123
APP_URL      ?= http://localhost:8080

COMPOSE   := docker compose
ORACLE    := oracle
NLS       := -e NLS_LANG=AMERICAN_AMERICA.AL32UTF8
CONN_LIB  := $(DB_USER)/$(DB_PASSWORD)@//localhost:1521/FREEPDB1
CONN_SYS  := system/$(SYS_PASSWORD)@//localhost:1521/FREEPDB1

# Выполнить SQL-файл из db/sql внутри контейнера Oracle
# $(1) - строка подключения, $(2) - имя файла
define run_sql
	printf '@/opt/library/%s\nEXIT\n' "$(2)" | $(COMPOSE) exec -T $(NLS) $(ORACLE) sqlplus -s "$(1)"
endef

.DEFAULT_GOAL := help
.PHONY: help up start down restart rebuild reset clean status wait open \
	    logs logs-db logs-api logs-web sql sql-sys schema demo roles

help: ## Показать список команд
	@echo "Использование: make <команда>"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | \
	    awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

# ---------- Запуск и остановка ----------

up: ## Собрать и запустить всё, дождаться готовности базы
	$(COMPOSE) up -d --build
	@$(MAKE) --no-print-directory wait
	@echo ""
	@echo "Готово: $(APP_URL)"

start: ## Запустить без пересборки образов
	$(COMPOSE) up -d
	@$(MAKE) --no-print-directory wait

down: ## Остановить контейнеры (данные базы сохраняются)
	$(COMPOSE) down

restart: ## Перезапустить контейнеры
	$(COMPOSE) restart

rebuild: ## Пересобрать API и сайт после изменения кода (база не трогается)
	$(COMPOSE) up -d --build api web

reset: ## Удалить базу и создать заново с тестовыми данными
	$(COMPOSE) down -v
	@$(MAKE) --no-print-directory up

clean: ## Удалить всё: контейнеры, базу, собранные образы
	$(COMPOSE) down -v --rmi local

# ---------- Состояние ----------

status: ## Состояние контейнеров
	$(COMPOSE) ps

wait: ## Дождаться, пока Oracle создаст базу (до 10 минут)
	@echo "Жду готовности Oracle (первый запуск занимает несколько минут)..."
	@i=0; \
	until $(COMPOSE) logs $(ORACLE) 2>/dev/null | grep -q "DATABASE IS READY TO USE"; do \
	    i=$$((i+1)); \
	    if [ $$i -gt 120 ]; then \
	        echo "Oracle не запустился за 10 минут. Смотрите: make logs-db"; exit 1; \
	    fi; \
	    printf "."; sleep 5; \
	done; \
	echo ""; echo "Oracle готов"

open: ## Открыть сайт в браузере
	@if command -v xdg-open >/dev/null 2>&1; then xdg-open $(APP_URL); \
	elif command -v open >/dev/null 2>&1; then open $(APP_URL); \
	else cmd.exe /c start $(APP_URL) 2>/dev/null || echo "Откройте $(APP_URL)"; fi

logs: ## Логи всех контейнеров (Ctrl+C - выход)
	$(COMPOSE) logs -f

logs-db: ## Логи Oracle
	$(COMPOSE) logs -f $(ORACLE)

logs-api: ## Логи API
	$(COMPOSE) logs -f api

logs-web: ## Логи nginx
	$(COMPOSE) logs -f web

# ---------- Работа с базой ----------

sql: ## Консоль SQL*Plus от пользователя lib
	$(COMPOSE) exec $(NLS) $(ORACLE) sqlplus "$(CONN_LIB)"

sql-sys: ## Консоль SQL*Plus от SYSTEM
	$(COMPOSE) exec $(NLS) $(ORACLE) sqlplus "$(CONN_SYS)"

schema: ## Пересоздать схему и тестовые данные (без перезапуска контейнеров)
	$(call run_sql,$(CONN_LIB),library_schema.sql)

demo: ## Выполнить демонстрационный скрипт demo.sql (меняет данные)
	$(call run_sql,$(CONN_LIB),demo.sql)

roles: ## Создать роли и пользователей librarian1 / reader1
	$(call run_sql,$(CONN_SYS),roles.sql)
