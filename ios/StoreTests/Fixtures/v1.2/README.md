# Данные Probe Lab 1.2

Что версия 1.2 (build 3) оставляет на телефоне. Файлы записаны кодом 1.2; генератор `writeFixtures()` остался в архивном репозитории Probe Lab, здесь его нет: он записал бы их сегодняшним кодом.

**Заморожены с 2026-11-24, когда 1.2 вышла в App Store:** не перегенерировать. Любая следующая версия обязана их читать, при смене формата пишется миграция, а `Version12DataTests` дополняется.

Данные выдуманные: адреса из документационных диапазонов (203.0.113.0/24, 198.51.100.0/24, AS64500), свои UUID, имена вроде «Home».

## Файлы

| Фикстура | Где лежит у пользователя | Кто пишет и читает |
|---|---|---|
| `probelab-history.json` | `Application Support/probelab-history.json`, массив `HistoryEntry` в JSON (`JSONEncoder` по умолчанию, даты — секунды от 2001-01-01) | `HistoryStore` |
| `history-export.json` | Файл «История → Экспорт → Полные данные (JSON)»; его же импортирует другой телефон | `HistoryDocument.file` / `HistoryDocument.decode` |
| `defaults.plist` | `UserDefaults.standard` (ключи ниже) | см. таблицу |

В истории: LAN-сессия с роутером и прибором Mi Home и проверкой по Wi‑Fi (вердикт доступа «фильтруется»), сессия с проверкой через сотовую сеть («только белый список»), сессия Bluetooth и импортированная сессия. LAN-сессия хранит устройства (вкладка «Сеть») и проверки (вкладка «Интернет») вместе, как в 1.0.

## Ключи UserDefaults

| Ключ | Тип | Что значит |
|---|---|---|
| `autosaveHistory` | Bool | Сохранять сканы в историю (по умолчанию `true`) |
| `notifyNewDevices` | Bool | Уведомлять о новых устройствах (по умолчанию `true`) |
| `probeViaVpn` | Bool | Маршрут проверок: через VPN (`ProbeRoute.vpnKey`) |
| `probeCellular` | Bool | Маршрут проверок: сотовая сеть (`ProbeRoute.cellularKey`); оба выключены — Wi‑Fi |
| `watchedResources` | [String] | «Мои сайты» (`ResourceWatch`) |
| `traceTarget` | String | Последняя цель трассировки |
| `hideTrusted` | Bool | Прятать доверенные устройства в списке сети |
| `bleSort` | String | Сортировка Bluetooth: `signal`, `name`, `recent` |
| `bleNamedOnly` | Bool | Фильтр Bluetooth: только с именем |
| `bleConnectableOnly` | Bool | Фильтр Bluetooth: только с подключением |
| `bleShowOutOfRange` | Bool | Показывать ушедшие из зоны устройства |
| `speedServer` | String | `cloudflare`, `mlab` или `mlab:<машина>` |
| `useWiFiName` | Bool | Ключ сети по SSID (нужна геопозиция) |
| `knownHosts` | Data (JSON) | `[ключ сети: {baselineAt, firstSeen: [отпечаток: дата]}]` |
| `deviceLabels` | Data (JSON) | `[отпечаток: {name, trust, note}]` |
| `watchList` | [String] | UUID отслеживаемых Bluetooth-устройств |
| `assistant.engine` | String | Движок ассистента: `automatic`, `ministral`, `apple` |
| `assistant.selectedModel` | String | Выбранная модель из `AssistantModels.json` |
| `assistant.wifiOnly` | Bool | Скачивать модель только по Wi‑Fi (по умолчанию `true`) |
| `assistant.summariesFolder`, `assistant.recordingFolder` | String (UUID) | Папка сводок по умолчанию и папка, куда пишутся новые |
| `lock.enabled`, `lock.hideInSwitcher` | Bool | Блокировка Face ID; скрывать в переключателе приложений (по умолчанию `true`) |
| `lock.grace` | Int | Через сколько секунд блокировать: 0, 60, 300 |
| `web.enabled`, `web.confirm`, `web.readPages`, `web.useMeaning` | Bool | Веб-поиск: включён, показывать запрос, читать страницы, отбирать по смыслу |
| `web.provider`, `web.wikiLanguage`, `web.searxng` | String | Сервис поиска, язык, адрес SearXNG |
| `web.count`, `web.pagesToRead` | Int | Сколько брать результатов и страниц (1–5) |

Сводки (`Application Support/Assistant/summaries.sqlite`) сюда не входят: их формат ведут миграции GRDB в `ChatStore`. Ключи поисковых сервисов лежат в связке ключей. `proTestOverride` есть только в Debug-сборках, `talks.consented` — только со сборочным флагом `TALKS`.
