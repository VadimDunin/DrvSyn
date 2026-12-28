# Player Arrest Mechanic

This addon implements a player pursuit/arrest mechanic in the style of
NFS: Most Wanted and earlier titles (NFS 3: Hot Pursuit, NFS 4: High
Stakes).

## Original mechanics

Police cars try to ram the player's car. The player can escape the
pursuit as long as the car damage does not reach a critical level —
or until the car flips over and can no longer move, or falls into water.

## Arrest conditions

When the arrest mechanic is triggered, there is a chance the player
will be arrested.

- If police cars are very close to the player and the player is moving
  too slowly or standing still, they will be arrested.
- At a high wanted level (above 80%), dropping below 10 km/h near the
  police is strictly prohibited — it leads to an immediate arrest.
- The more police cars pursue the player, the faster the arrest
  happens once the opportunity arises: two cars work twice as fast as
  one, three cars — three times as fast.

## If the player escapes

If the player breaks away and manages to gain speed at least for a
moment, the arrest procedure starts over from the beginning next time.




# Механика ареста игрока

Этот аддон реализует механику поимки игрока в стиле NFS: Most Wanted
и более ранних частей серии (NFS 3: Hot Pursuit, NFS 4: High Stakes).

## Оригинальная механика

Машины полиции пытаются таранить машину игрока. Игрок может уходить
от погони до тех пор, пока повреждения его автомобиля не достигнут
критического уровня — либо пока он не перевернётся и не потеряет
возможность двигаться, или не попадёт в воду.

## Условия ареста

При активации механики поимки появляется вероятность, что игрока
арестуют.

- Если полицейские машины находятся очень близко к игроку, а сам игрок
  движется слишком медленно или стоит на месте — он будет арестован.
- При высоком уровне розыска (более 80%) сбрасывать скорость ниже
  10 км/ч рядом с полицией вообще нельзя — это приведёт к немедленному
  аресту.
- Чем больше машин преследуют игрока, тем быстрее он будет арестован,
  как только появится возможность: две машины — вдвое быстрее, чем одна,
  три машины — втрое быстрее.

## Если игрок вырвался

Если игроку удалось оторваться и хотя бы ненадолго набрать скорость —
процедура ареста в следующий раз начнётся с нуля.
