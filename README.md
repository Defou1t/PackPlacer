# Pack Placer

ArcheAge Classic addon by **Ako/Defou1t** (beta).

Draws on the ground where a trade pack will land when you put it down, plus the free spots right next to packs you have already put down. This makes it easy to set packs in neat rows without gaps or overlaps.

Рисует на земле, куда ляжет торговый пак, и свободные места вплотную к уже поставленным пакам, чтобы ставить паки ровными рядами без зазоров и наложений. Описание на русском — ниже.

## Features

- **Yellow outline:** where the next pack goes. It turns **green** when you stand on a free spot next to a pack.
- **Stamps:** every pack you put on the ground is remembered. White outlines mark earlier packs, orange marks the last one, and blue crosses mark the free spots around them (8 per pack, diagonals included). Only packs within 7 m are drawn.
- **Ground or vehicle:** the game's own spell tells them apart. "Drop Specialty" is a pack on the ground and gets stamped; "Store Trade Pack" is a pack going into a vehicle or storage and does not.
- Every item on your back except gliders counts as a pack: cheese, honey, other trade packs, fish.
- **Bar:** pack picture, On/Off, square or round grid, **C** clear, **U** undo (newest first), **R** redo, **O** remove the oldest stamp, a compass and settings. The bar folds down to the pack picture and On/Off.
- **Scarecrow field (F on the bar):** the game shows a field's border only while you hold a sapling, so the addon draws it itself. Stand in the middle of the field, press **F**, then "Set 8x8 here" or "Set 16x16 here"; N / S / W / E move the border by 1 m. Up to 20 fields are remembered.
- **Settings:** outline size and offset, facing mode (camera by default), outline without a pack, auto-stamping and more.

Limits: addons cannot cast skills, so you put the pack down yourself, with your key or the "Drop Trade Pack" skill. The game gives addons no character facing, so the outline follows the camera; in game the character faces the camera's way.

See `README.txt` for the full manual. It is in English.

## По-русски

- **Жёлтая рамка** показывает, куда ляжет следующий пак. Она становится **зелёной**, когда ты стоишь на свободной клетке рядом с паком.
- **Штампы:** аддон запоминает каждый пак, поставленный на землю. Белым обведены прошлые паки, оранжевым — последний, голубые крестики отмечают свободные клетки вокруг: 8 на пак, вместе с диагоналями. Рисуются только паки в радиусе 7 м.
- Пак, положенный в машину или хранилище, не штампуется: аддон отличает это по заклинанию игры.
- Паком считается всё, что висит на спине, кроме глайдеров.
- **Панель:** картинка пака, On/Off, квадратная или круглая сетка, **C** очистить, **U** отменить, **R** вернуть, **O** убрать самый старый штамп, компас и настройки.
- **Поле пугала (F на панели):** игра показывает границу поля, только пока в руках саженец, поэтому аддон рисует её сам. Встань в середину поля, нажми **F**, потом «Set 8x8 here» или «Set 16x16 here»; N / S / W / E двигают границу на 1 м. Запоминается до 20 полей.
- Положить пак аддон не может, потому что аддоны не умеют применять навыки. Клади пак своей клавишей.

Установка: положи папку `PackPlacer` в `Документы\AAClassic\Addon\` и включи аддон в окне Addons. Или установи его через Classic Addon Manager.
