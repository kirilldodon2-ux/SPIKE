# SPIKE — Welcome / раскрытие из брови

## Текущий проход v04 · English / русский · 2026-10-08

Решение владельца2026-10-08 после обсуждения Spotify: оставить текущий вариант с собственными щелчками и пульсом; треки из записи не добавлять. EN/RU v04 остаются текущими экспортами, новый музыкальный проход не поручен.

По запросу владельца точечно доведены English титры, затем на том же монтаже собрана русская копия. Welcome теперь `Welcome to`, добавлены кредиты Кристи; подписи прямо объясняют Music слева, Deep/live changes, материал, свою картинку/эффект, audio-reactive ASCII и Mirror справа. `GitHub · dodon.one` сохранено. Картинка/камера/реальные действия и18s timing прежние.

В исходной записи UI меню русский: English обозначает язык редакторских титров, не локализованную app. Сам UI/курсор не заменяются. Native English localization и новая запись не входят в этот монтажный проход.

Чтобы не пересобирать весь picture master, `--captions-en`/`--captions-ru` рисуют alpha-полосы титров поверх v03. Под прежним текстом восстанавливается фон тем же композитором; caption bands не закрывают настройки. H.264 перекодируется один раз для overlay; AAC stream копируется без изменений. Нет новых зависимостей, агентов, app build/capture/commit/upload. Все предыдущие exports и оригиналы сохранены.

```sh
./promo/spike-10s/live-build.command --captions-en --stills
./promo/spike-10s/live-build.command --captions-en
./promo/spike-10s/live-build.command --captions-ru
# Повторный mux/QA готового alpha layer:
./promo/spike-10s/live-build.command --captions-ru --mux-only
```

EN: `output/live-final-en/SPIKE-promo-en-v04.mp4`,3197263 bytes; RU: `output/live-final-ru/SPIKE-promo-ru-v04.mp4`,3216896 bytes. Оба18.000s/1080 frames/1080p60 H.264/yuv420p + AAC48kHz stereo; full video/audio decode exit0, JS/zsh syntax passed. Проверены ключевые stills обоих языков и decoded frames English intro/Deep + русский финал. Source timing равен v03, AAC packet hashes совпали, v03 MP4 SHA unchanged. Остались owner playback/listening и субъективный темп/читаемость.

Источник треков в записи — Spotify. Музыка из source audio не добавлялась, используется прежний собственный quiet clicks/pulse. Non-profit и названия треков не установлены как разрешение использовать записи в promo. [Spotify listener terms](https://www.spotify.com/ie/legal/end-user-agreement/) описывают личное использование сервиса; конкретные права на эти записи не подтверждены. Пример [YouTube про credits/non-profit](https://support.google.com/youtube/answer/2797449?hl=en) был о публикации, а не источнике музыки. Это не заключение, что любое личное non-commercial video запрещено.

## Предыдущая версия v03 · 2026-10-08

По новому запросу изменён финал16.35–18s: надпись Кристи занимает почти весь display ноутбука, цветные буквы раскрываются масками вдоль штрихов. Порядок линий — редакторская анимация цельного PNG, не восстановленная история кисти автора. В завершённом кадре показан точный исходный рисунок. Подпись теперь `Free preview · GitHub · dodon.one`; она появляется после отъезда камеры, без наложения на ноутбук.

Дополнительное steering пользователя: убрать коричневый каменный берег. На всём desktop оставлен плавный исходный градиент, удалён силуэт берега. Native UI, Welcome, остальные сцены и18s timing сохранены. WAV копируется из v02 без изменений; исходная музыка по-прежнему исключена. v02/v01 exports и original PNG сохранены отдельно.

```sh
./promo/spike-10s/live-build.command --outro --stills
./promo/spike-10s/live-build.command --outro
./promo/spike-10s/live-build.command --outro --mux-only
```

Результат: `output/live-kristi-outro/SPIKE-welcome-kristi-v03.mp4`. Команда `--kristi` сохраняет маршрут предыдущей v02; `--outro` включает Кристи автоматически. Проверено:18.000s,1080 frames,1920×1080/60fps H.264/yuv420p + AAC48kHz stereo,2877118 bytes. Полный video/audio decode exit0;36 decoded contact frames и3 full-res decoded frames (device/reveal/final) осмотрены. WAV и decoded audio побайтно совпали с v02; preservation hashes для5 файлов и135 local doc links прошли. Intro stills и source timing прежние. SHA-256 MP4: `0baf5dc60d75ecb63618264a6770a62dd6d2fef155f20e6fc1003972be2b28b1`. Full playback/listening и subjective motion — owner review.

## Предыдущая версия v02 · 2026-10-08

Пользователь передал рисунок Кристи и попросил добавить кастомизацию правого значка, убрать шаг с ПКМ перед Deep. Собран монтаж на18s: Welcome с буквами Кристи → ноутбук → раскрытие Media/ASCII → готовый Deep → материал → «Картинка»/Orbit → интенсивность ASCII → Mirror/photo → collapse. Дополнительные3s дают1s рисунку и2s вкладке «Картинка»; реальные UI-действия остаются1×. Экспорт и sampled final QA прошли; темп/звук — для пользовательской оценки.

[Оригинал Кристи](assets/README.md) архивирован побайтно. PNG3072×3072 уже имеет alpha:5 цветов разделяются на маски только в памяти композитора, буквы появляются по очереди, слегка покачиваются и уходят вверх. Скрытые RGB-области PNG шире видимой alpha; FFmpeg и Canvas независимо подтвердили одинаковую прозрачность, которая сохраняется в видео. Исходник не перерисован. Авторский рисунок не заменяет app icon или личную картинку внутри SPIKE.

## Исходник и представление устройства

Owner-supplied `Запись экрана — 2026-10-07 в 21.23.16.mov`:81.560s,1110×952, VFR H.264 + AAC48kHz stereo. Это partial capture: аппаратный notch и полный display отсутствуют. Оригинал не меняется; нужные интервалы извлекаются в ignored cache и приводятся к60fps без ускорения. Source audio в монтаж не включён, только собственные quiet clicks/pulse.

`live.mjs` рисует собственную условную рамку ноутбука и физический black notch. Это редакторское представление размещения, не официальный Apple asset или точные hardware dimensions. Снаружи capture нарисован отдельный scenery по edge colours; native UI/cursor внутри поверхности настоящие. Camera moves принадлежат монтажу, не приложению. Меню ПКМ вырезано полностью: с Media переходим к уже открытому Deep.

## Раскладка v02 · 18s

| Film time | Source time | Кадр |
| --- | --- | --- |
|0–2s|Авторская графика / motion|Welcome / рисунок Кристи, пять букв с задержкой и мягким движением|
|2–2.95s|Held frame at0.35s|Ноутбук выезжает; камера приближается к collapsed SPIKE|
|2.95–5.1s|0.35–2.50s|Настоящее раскрытие Media и движение ASCII|
|5.1–7.35s|23.50–25.75s|Deep уже открыт на Appearance/Glass; без ПКМ|
|7.35–8.6s|25.80–27.05s|Glass → розовый обычный материал|
|8.6–10.6s|52.25–54.25s|«Картинка»: PNG/JPEG/GIF и «Сменить картинку…», реальный выбор Orbit, движение правого значка|
|10.6–13.3s|66–68.7s|«Визуал»: интенсивность растёт, ASCII меняется наверху|
|13.3–15.4s|10.05–12.15s|Живой Mirror / клик и сохранение фото|
|15.4–16.35s|80.6–81.55s|Настоящее сворачивание, камера отдаляется|
|16.35–18s|Последний native frame + motion|Compact у notch, SPIKE / GitHub CTA|

Held frame0.95s помогает приблизить камеру: это монтажная пауза, не задержка отклика приложения. Между source intervals есть cuts, это не непрерывный take. Вкладка «Картинка» показывает доступное действие выбора файла и смену эффекта; фактическая загрузка нового PNG/JPEG/GIF не была записана и не подделана. Вся палитра и Mirror video-recording сюда не включены.

## Команды / локальные результаты

```sh
./promo/spike-10s/live-build.command --kristi --stills
./promo/spike-10s/live-build.command --kristi
./promo/spike-10s/live-build.command --kristi --mux-only
```

Новая версия: `output/live-kristi/SPIKE-welcome-kristi-v02.mp4`, poster/contact sheet/keyframes/metadata/timeline. Прежняя15s `output/live-study/SPIKE-welcome-live-v01.mp4` сохранена отдельно; SHA-256 проверен до/после. Для повторения установить `SPIKE_PROMO_SOURCE` на movie и при необходимости `SPIKE_PROMO_ART` на исходный PNG. Без `--kristi` остаётся прежний15s маршрут. Shared cache source frames находится в `output/live-study/frames/`; `deep-clean` и `identity` имеют отдельные имена.

Illustration/media/cache остаются ignored/local, guide/scripts/brief входят в source selection. App/release, permissions и оригиналы неизменны; без capture/commit/push/upload. Полный playback/listening и subjective motion остаются владельцу.

## Проверка v02

Final18.000s,1080 frames,1920×1080/60fps H.264/yuv420p + AAC48kHz stereo,2833831 bytes. Полный video/audio decode exit0;36 decoded contact frames и4 full-res keyframes (art/Deep entry/Identity/end) осмотрены. В первом Deep frame отсутствует ПКМ. JS/zsh/Python syntax и asset byte-copy/SHA прошли, предыдущий v01 MP4 неизменен. Source WAV peak−22.0dBFS/RMS−44.6dBFS, исходная музыка не включена. Full playback/listening и small-screen readability не объявлены проверенными.

## Предыдущая v01 · 2026-10-07

15s Welcome с временным Pulse → собственный laptop/notch → Media/ASCII → Deep/material/visual → Mirror/photo → collapse. Final1080p60 H.264/yuv420p + AAC48kHz stereo,900 frames/15.000s,2584008 bytes; full decode/30 decoded contact frames +6 full-res keyframes passed. WAV peak−22/RMS−43.9dBFS. Арт тогда ожидался, «Картинка» не показана, ПКМ вошло в начало Deep. Эта версия и предыдущий10s still-study остаются reference, новый cut их не перезаписывает.
