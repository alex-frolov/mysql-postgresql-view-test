# db-view bench — тестовый стенд «VIEW в MySQL и PostgreSQL»

Тестовый стенд: как ведут себя VIEW в MySQL 8.4 и PostgreSQL 17 на одних данных.
Домен: заказы/платежи. Данные детерминированы (без RAND), воспроизводимы.

## Состав

```
repo/
├── docker-compose.yml        # MySQL 8.4 (:3307) + PostgreSQL 17 (:5433)
├── mysql/init/               # авто-инициализация при первом старте (по алфавиту)
│   ├── 01-schema.sql         # merchants, customers, orders, order_items, payments
│   ├── 02-seed.sql           # 1M orders / ~2M items / ~780k payments
│   ├── 03-indexes.sql        # индексы после сида
│   ├── 04-views.sql          # V1..V5: простая, агрегат, каскады x2/x3, ORDER BY-trap
│   └── 99-analyze.sql        # ANALYZE + контроль счётчиков
├── postgres/init/
│   ├── 01-schema.sql … 04-views.sql   # зеркально MySQL
│   ├── 05-matviews.sql       # mv_merchant_daily + unique index
│   └── 99-analyze.sql
└── bench/
    ├── cases/*.sql           # кейсы: один файл = один запрос
    ├── run-bench.sh          # замер одного кейса (серверное время)
    ├── explain.sh            # план кейса (EXPLAIN ANALYZE / ANALYZE BUFFERS)
    ├── tmp-stats.sh          # снимок темповых счётчиков (дельты до/после)
    ├── cache-experiment.sh   # кеш и VIEW: плоская серия, буферы, cold/warm
    └── run-all.sh            # полный прогон матрицы -> experiment/<date>-<slug>/

experiment/                   # результаты прогонов (генерируется, в git не входит)
```

## VIEW-набор (одинаков в обеих СУБД)

| View | Что демонстрирует |
|---|---|
| `v_orders` | Простая inline-view — кандидат на MERGE/folding |
| `v_merchant_daily` | Агрегация JOIN-less GROUP BY — TEMPTABLE/материализация |
| `v_merchant_totals` | Каскад ур.2: SUM поверх дневного агрегата |
| `v_top_merchants` | Каскад ур.3: + join со справочником |
| `v_recent_orders` | ORDER BY внутри view — «иллюзия порядка» |
| `mv_merchant_daily` (только PG) | Материализованная view: чтение vs REFRESH |

## Кейсы

| Кейс | Сравнивает |
|---|---|
| `s1-direct/view/subquery/cte` | Простой фильтр: базовая линия против трёх обёрток |
| `a1-direct` vs `a1-view/subquery/cte` | Предикаты ДО агрегации vs фильтр ПОСЛЕ полной агрегации |
| `a2-direct` vs `a2-cascade` | Однопроходный GROUP BY vs каскад из 3 уровней |
| `l1-limit-*` | LIMIT поверх view с внутренним ORDER BY (+ фильтр снаружи) |
| `m1-matview-read/refresh` (PG) | Чтение снапшота vs цена пересчёта |

## Запуск

```bash
cd repo

# первый старт (инициализация + сид, несколько минут):
docker compose up -d --wait

# пересоздать данные с нуля (тома НЕ удаляются):
ORDERS=1000000 EXTRA_TABLES=1 bash reseed-mysql.sh
ORDERS=1000000 EXTRA_TABLES=1 bash reseed-postgres.sh

# полный прогон матрицы (результаты в experiment/<date>-<slug>/):
bash bench/run-all.sh baseline

# масштабный ряд (рост объёма, orders-only):
SCALES="250000 1000000 4000000" bash bench/scale-experiment.sh

# write-эксперимент (вставки vs вставки+читатели view):
DUR=15 bash bench/write-experiment.sh

# cache-эксперимент (кеш результатов отсутствует; буферы; опц. cold/warm):
RUNS_FLAT=30 bash bench/cache-experiment.sh          # базово
COLD=1 bash bench/cache-experiment.sh                # + рестарт контейнеров

# отдельные операции:
bash bench/run-bench.sh pg a1-view              # тайминги кейса
bash bench/explain.sh mysql a2-cascade          # план кейса
bash bench/tmp-stats.sh pg                      # снимок temp-счётчиков
bash bench/res-mon.sh out.csv 2 &               # сэмплер CPU/mem/кеша в фоне
```

Порты наружу: MySQL `127.0.0.1:3307` (root/root), PostgreSQL `127.0.0.1:5433` (bench/bench).
Доступы локальные, только для стенда; наружу порты не пробрасывать.

## Эксперименты

| Скрипт | Вопрос | Результат |
|---|---|---|
| `run-all.sh` | direct vs VIEW vs subquery vs CTE; каскады; matview | `experiment/*-baseline` |
| `scale-experiment.sh` | как растёт разрыв с объёмом данных | `experiment/*-scale` |
| `write-experiment.sh` | цена читателей VIEW для записи; REFRESH после churn | `experiment/*-writes` |
| `cache-experiment.sh` | отсутствие кеша результатов для VIEW; view/matview = вычисления, не IO | `experiment/*-cache` |

## Методика и оговорки

- Замеряется **серверное время** (MySQL: корневой `actual time` EXPLAIN ANALYZE;
  PG: `Execution Time` JSON), а не wall-clock клиента — меньше шума.
- Отчёт min/median/avg/max по 7 прогонам после 3 warmup.
- Docker Desktop на macOS: абсолюты зависят от машины; сравниваем
  **относительные разницы** и форму планов, не абсолютные мс.
- Кэш прогревается warmup-ами: измеряем стоимость плана, не диска с холода.
- Окно запросов фиксировано: `2026-06-01 .. 2026-07-01`, merchant_id = 42.
