#!/usr/bin/env python3
"""Рендер mem.md из mem.tsv (см. bench/mem-experiment.sh).

Usage: python3 bench/mem-report.py <exp-dir>
Таблицы: стратегия × объём, отдельно MySQL и PostgreSQL, отдельно точечный
и широкий запрос. Единица — КБ; NA там, где кейс к СУБД не применим.
"""
import sys
import os
from collections import defaultdict

EXP = sys.argv[1] if len(sys.argv) > 1 else "."
TSV = os.path.join(EXP, "mem.tsv")

# case -> (группа, человекочитаемая стратегия)
LABELS = {
    "s1-direct":          ("Точечный запрос", "без VIEW"),
    "s1-view":            ("Точечный запрос", "простая VIEW"),
    "a1-direct":          ("Точечный агрегат", "без VIEW"),
    "a1-view":            ("Точечный агрегат", "агрегирующая VIEW"),
    "agg-read":           ("Точечный агрегат", "материализованная VIEW / agg-таблица"),
    "m1-matview-read":    ("Точечный агрегат", "материализованная VIEW (нативная)"),
    "f1-simple-direct":   ("Широкое окно, без группировки", "без VIEW"),
    "f1-simple-view":     ("Широкое окно, без группировки", "простая VIEW"),
    "f1-agg-direct":      ("Широкое окно, агрегат", "без VIEW"),
    "f1-agg-view":        ("Широкое окно, агрегат", "агрегирующая VIEW"),
    "f1-agg-read":        ("Широкое окно, агрегат", "материализованная VIEW / agg-таблица"),
    "f1-matview-read":    ("Широкое окно, агрегат", "материализованная VIEW (нативная)"),
    "a2-direct":          ("Все продавцы за всё время", "без VIEW (один проход)"),
    "a2-cascade":         ("Все продавцы за всё время", "каскад из трёх VIEW"),
    "m1-agg-rebuild":     ("Поддержка снапшота", "полный rebuild agg-таблицы"),
    "m1-matview-refresh": ("Поддержка снапшота", "REFRESH MATERIALIZED VIEW"),
}
ORDER = [
    "Точечный запрос", "Точечный агрегат", "Широкое окно, без группировки",
    "Широкое окно, агрегат", "Все продавцы за всё время", "Поддержка снапшота",
]

vals = defaultdict(dict)       # (db, case, metric) -> {scale: value}
scales, orders_actual = [], {}
with open(TSV, encoding="utf-8") as fh:
    next(fh)
    for line in fh:
        p = line.rstrip("\n").split("\t")
        if len(p) != 5:
            continue
        scale, db, case, metric, value = p
        if scale not in scales:
            scales.append(scale)
        if metric == "orders_actual":
            orders_actual[(scale, db)] = value
            continue
        vals[(db, case, metric)][scale] = value

scales.sort(key=int)


def human(scale):
    return f"{int(scale):,}".replace(",", " ")


DML = ("m1-agg-rebuild", "m1-matview-refresh")


def cell(db, case, metric, scale):
    v = vals.get((db, case, metric), {}).get(scale)
    if v is None:
        return "NA"
    # для DML EXPLAIN не снимается: узловых метрик просто нет
    if db == "pg" and case in DML and metric in ("peak_kb", "disk_kb", "planner_kb"):
        return "н/д"
    return v


def table(db, metric, cases, title, note=""):
    out = [f"### {title}", ""]
    if note:
        out += [note, ""]
    out.append("| Сценарий | Стратегия | " + " | ".join(f"{human(s)} заказов" for s in scales) + " |")
    out.append("|---|---|" + "---|" * len(scales))
    for grp in ORDER:
        for c in cases:
            if LABELS.get(c, ("", ""))[0] != grp:
                continue
            if all(cell(db, c, metric, s) == "NA" for s in scales):
                continue
            row = [grp, LABELS[c][1]] + [cell(db, c, metric, s) for s in scales]
            out.append("| " + " | ".join(row) + " |")
    out.append("")
    return "\n".join(out)


cases = list(LABELS)
doc = []
doc.append("## MySQL 8.4 — пиковая память запроса, КБ\n")
doc.append("Прирост `HIGH_NUMBER_OF_BYTES_USED` по треду соединения за сессию "
           "(`performance_schema.memory_summary_by_thread_by_event_name`). "
           "Буферный пул сюда не входит — это рабочая память самого запроса.\n")
doc.append(table("mysql", "peak_kb", cases, "Пик памяти на запрос"))
doc.append(table("mysql", "tmp_tables", cases, "Временных таблиц создано (session `Created_tmp_tables`)"))
doc.append(table("mysql", "tmp_disk", cases, "Из них на диске (`Created_tmp_disk_tables`)",
                 "Ноль везде — при `temptable_max_ram=1G` всё поместилось в ОЗУ."))

doc.append("## PostgreSQL 17 — память запроса, КБ\n")
doc.append("`Memory Usage` / `Memory` / `Peak Memory Usage` узлов плана из "
           "`EXPLAIN (ANALYZE, BUFFERS, MEMORY)`. Ноль означает, что рабочих узлов "
           "(Sort/HashAggregate) в плане нет вовсе.\n")
doc.append(table("pg", "peak_kb", cases, "Рабочая память узлов плана"))
doc.append(table("pg", "disk_kb", cases, "Спилл на диск, КБ",
                 "Сумма `Disk Usage` (HashAggregate) и `Sort Method: external merge … Disk`. Ненулевое значение = `work_mem` (4 МБ) не хватило. Ноль в таблице выше при ненулевом спилле здесь означает, что сортировка ушла на диск целиком и в памяти не отчиталась."))
doc.append(table("pg", "planner_kb", cases, "Память планировщика, КБ (`allocated`)"))
doc.append(table("pg", "ctx_delta_kb", cases, "Прирост памяти backend-процесса за сессию, КБ",
                 "`pg_backend_memory_contexts`: включает разбор, план и кеши сессии."))

hdr = ["# Память (ОЗУ) по стратегиям чтения: VIEW vs таблица", "",
       "Источник: `mem.tsv`, скрипт `repo/bench/mem-experiment.sh`.", ""]
hdr.append("| Объём | orders в MySQL | orders в PG |")
hdr.append("|---|---|---|")
for s in scales:
    hdr.append(f"| {human(s)} | {orders_actual.get((s,'mysql'),'?')} | {orders_actual.get((s,'pg'),'?')} |")
hdr.append("")

MAIN = [("без VIEW", "a1-direct", "f1-agg-direct"),
        ("простая VIEW", "s1-view", "f1-simple-view"),
        ("агрегирующая VIEW", "a1-view", "f1-agg-view"),
        ("материализованная VIEW / agg-таблица", "agg-read", "f1-agg-read")]
hdr.append("## Ответ одной таблицей: рабочая память на один запрос, КБ")
hdr.append("")
hdr.append("Точечный агрегат (один продавец, один месяц) — верхняя строка каждой пары; "
           "широкое окно (все продавцы за месяц) — нижняя.")
hdr.append("")
hdr.append("| Стратегия | Запрос | " + " | ".join(f"MySQL {human(s)}" for s in scales) +
           " | " + " | ".join(f"PG {human(s)}" for s in scales) + " |")
hdr.append("|---|---|" + "---|" * (len(scales) * 2))
for name, pt, wide in MAIN:
    for lbl, c in (("точечный", pt), ("широкий", wide)):
        row = [name if lbl == "точечный" else "", lbl]
        row += [cell("mysql", c, "peak_kb", s) for s in scales]
        row += [cell("pg", c, "peak_kb", s) for s in scales]
        hdr.append("| " + " | ".join(row) + " |")
hdr.append("")
hdr.append("Метрики разной природы и между СУБД напрямую не сравниваются: у MySQL это "
           "вся память треда соединения, у PostgreSQL — только рабочие узлы плана "
           "(остальное живёт в общем `shared_buffers`). Сравнивать нужно колонки внутри одной СУБД.")
hdr.append("")

open(os.path.join(EXP, "mem.md"), "w", encoding="utf-8").write(
    "\n".join(hdr) + "\n".join(doc) + "\n")
print("mem.md записан")
