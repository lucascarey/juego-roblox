# Cómo hacer una especie nueva (aprendido con Musgo)

Guía paso a paso y errores ya cometidos, para no repetirlos. Musgo es la especie de referencia
(`musgo()` en `tools/creatures.py`).

## 1. Referencias de Lucas

- Él genera con ChatGPT las planillas de adulto (frente, perfil, atrás, arriba, 3/4), cría (perfil y 3/4)
  y huevo. Con eso alcanza; la joven sale sola por interpolación.
- Antes de modelar, definir el **rasgo de cría** de la especie (cabeza, patas, ojos, cuernos…): es el
  que se agranda en la cría. No agrandar los ojos por defecto.
- Escala: medir en la imagen en píxeles y pasar a studs (Musgo: ~30 px = 1 stud). El jugador de
  Roblox mide 5 studs.

## 2. Modelo (`tools/creatures.py`)

- Solo cajas. Cada caja = una pieza rígida con Motor6D. Medidas en múltiplos de 0.25 stud.
- **Nombres que el animador reconoce** (si se respetan, todo funciona sin código nuevo):
  `Rear` (raíz del cuerpo, caderas), `Chest` (cuelga de Rear: flexión de columna),
  `Neck1`/`Neck2`/`Head` (o `Neck`/`Head`), `LegFU/LegFL/LegBU/LegBL` + `L`/`R` (muslo y caña),
  `Tail1..N`, `Ant1/Ant2` + `L`/`R` (antenas), `Beard1/Beard2` (colgantes).
- La criatura mira a **-Z**. `mirrored()` define el lado **derecho (+X)**; el izquierdo se espeja,
  incluidas las rotaciones Y/Z.
- Signos de rotación X: positivo = la punta de una pieza que cuelga va hacia adelante (-Z); para una
  pieza que apunta hacia adelante, positivo = sube.
- `baby=` por pieza: número o `(x, y, z)` (por ejemplo, cuerpo más corto en la cría). La
  interpolación usa la curva `1-(1-edad)^2`: la joven ya tiene casi las proporciones adultas
  (con la recta, la joven quedaba cabezona).
- Cola de la cría: muy corta (`baby` 0.3–0.5), si no queda larguísima.
- Pintura: `skin=dict(belly=…, moss=…, mossTop=True)` con las rampas `body`/`belly`/`moss`. Los
  colores se ven más fríos/lila con la luz de Roblox: usar rosas/colores más cálidos que la referencia.
  Manchas grandes y pocas (densidad ~0.4); con más se ve como ruido de camuflaje.
- El huevo es otra "especie" de capas en cruz (`huevo_musgo()`); el animador lo detecta por `Capa1`.

## 3. Textura

- `uv run --with pillow tools/creatures.py` genera atlas + JSON.
- Subir el atlas: servir `assets/textures` con `python -m http.server 8765` (vía `uv run`) y usar
  `upload_image` del MCP de Studio con `http://127.0.0.1:8765/<archivo>?v=N`. Pegar el id en
  `src/shared/Textures.luau`. Cada cambio de atlas = subida nueva (id nuevo).
- Registrar la especie en `src/shared/Creatures/Species.luau` y sus números en
  `src/shared/Creatures/SpeciesStats.luau` (velocidades, salto, vida, stamina, daño, tiempos de
  levantarse).

## 4. Animación (ya es genérica, no hay que tocarla si se respetan los nombres)

`src/shared/Creatures/CreatureAnimator.luau`, corre en el cliente.
Errores que ya se resolvieron y no hay que reintroducir:
- Actualizar en **PreSimulation**, no en PreRender: con PreRender el cuerpo tironeaba, y además
  Studio lo frena cuando la ventana no tiene foco.
- La Root de los NPC llega del servidor a saltos (~15/s): se suaviza en el cliente (dos filtros,
  tasa 8). Con tasa 20 quedaban tirones.
- Los modelos tienen que ser **ModelStreamingMode Atomic** y el cliente esperar a que llegue
  `PrimaryPart`; si no, con streaming no se anima nada.
- Medidas (largo de pata, etc.) desde la **pose de reposo** (C0/C1), nunca desde las posiciones vivas.
- Los resortes llevan **subpasos**: sin eso, un cuadro lento los hace explotar (las patas
  "salían volando").
- Los apéndices (antenas, barba) reciben la inercia **filtrada** y con más amortiguación al moverse;
  si no, vibran al caminar.
- El IK busca el suelo **donde está el pie** (no bajo la cadera), con rayos que ignoran a todas
  las criaturas.

## 5. Jugable (`PlayAsCreature` + `CreatureControls`)

- El personaje es el modelo con Humanoid. La Root se sube a la altura del cuerpo (compensando los C0)
  y `HipHeight` = altura del cuerpo − media caja. Con la Root al ras del piso, en la cría daba
  HipHeight negativo y el Humanoid fallaba.
- Al aparecer, buscar el suelo con un rayo: la superficie del terreno no está donde dice el
  generador (en el corral está 2 studs más arriba), y aparecer adentro del terreno = caer al vacío.
- Saltar: `JumpPower` en 0 y salto propio (carga 0.22 s y `ChangeState(Jumping)`). `Humanoid.Jump =
  true` no sirve porque el script de controles de Roblox lo pisa cada cuadro.
- Clic derecho = cámara en Roblox: el cabezazo se decide al soltar (clic corto, sin arrastrar).
- Shift: `EnableMouseLockOption = false` (si no, Shift bloquea la cámara en vez de sprintar).
- Los golpes no pegan al propio grupo (atributo `Grupo`).

## 6. IA (`CreatureAI.server.luau`)

- Atributos en el modelo: `IA = true`, `Grupo`, `Rol` (`Madre`/`Lider`/`Cria`/`Joven`/`Solo`).
- Usa los números de `SpeciesStats`; una especie nueva con otro temperamento se ajusta en los
  puntajes de `think()`.

## 7. Probar en Studio (con el MCP)

- Si Rojo se desconecta, Studio no recibe cambios: comparar tamaños de `Source` contra los archivos
  y, si hace falta, aplicar con `multi_edit`. Pedirle a Lucas que reconecte el plugin.
- `require` desde `execute_luau` en modo edición queda **cacheado**: para reconstruir con código
  nuevo, clonar `Shared` (renombrando el original) y el servidor.
- En Play, las conexiones creadas desde `execute_luau` en el **servidor** mueren al terminar el
  comando; las del cliente sobreviven. Las demos de movimiento se manejan desde el cliente.
- No se pueden simular teclas reales: `Humanoid:Move` lo pisan los controles. Para moverse, usar
  `Humanoid:MoveTo`; para los botones, llamar al remote directo.
- Pasar `Terrain.Decoration = false` en zonas de prueba (el pasto alto tapa las patas).
- Si Lucas está en Play, no cortarlo: avisarle y esperar.
- Medir antes de mostrar: patinaje de patas, hueco pata-suelo, saltos de altura y vida/regeneración.
  Después, captura o video (los videos quedan en `C:\Users\Usuario\Pictures\LUCAS`, y Lucas los abre
  desde ahí).

## 8. Más errores resueltos (ronda de pulido)

- Patas con pie fijo (quieta, atacando o excavando): apuntar la pata al pie con una **rotación real**
  (`CFrame.fromAxisAngle`). Componer el adelante-atrás y el costado como dos ángulos sueltos falla con
  ángulos grandes y el pie no llega (patinaba 0.8–1.8 studs; ahora 0.05–0.17).
- Cola enroscada: girar primero hacia el costado y después inclinar (`fromEulerAnglesYXZ`); en el otro
  orden la cola no baja al suelo. Además hay una corrección medida por bloque hasta tocar el suelo.
- Salto: para saber si está en el aire, usar el **estado del Humanoid** (Jumping/Freefall).
  `FloorMaterial` sigue viendo el piso en saltos bajos de criaturas con patas largas. Durante el salto
  la gravedad baja al 55% con un VectorForce, para que el arco sea más lento y pesado.
- Pose en el aire: mezclar subiendo/bajando de forma continua según la velocidad vertical; con un
  if subida/bajada las patas saltaban de golpe en la cima.

## 9. Sonido y partículas

- Los efectos viven en `src/client/CreatureFX.luau` (lista `SOUNDS` con los ids). El animador avisa
  los momentos (`onEvent`): una especie nueva los recibe sola si respeta los nombres de piezas.
- Audio con el grafo nuevo (AudioPlayer -> Wire -> AudioEmitter en un Attachment). **No** existe
  `SoundService.ListenerLocation`: es `DefaultListenerLocation` y ya viene en Camera (Roblox crea el
  oyente solo). Esa línea rompía el script y dejaba a TODAS las criaturas sin animar: por eso
  `CreatureFX` se carga con `pcall` en `CreatureAnimation`.
- Antes de usar un sonido, verificar que carga (`AudioPlayer.IsReady`). ProSoundEffects (Creator
  Store) es la fuente segura; para pisadas de pasto no tenía, se usaron otras gratuitas.
- Pisadas: mínimo 0.22 s entre pasos de la misma pata y solo avanzando de verdad; si no, el límite
  apoyo/vuelo titila y suenan decenas por segundo.
- Partículas: texturas pixeladas propias (`tools/gen_particles.py`). Si son rápidas y chicas no se ven:
  terrones de 0.65 studs, vida de 0.7–1.1 s.
- Estilo de sonido elegido por Lucas: realista y suave. Musgo no tiene boca: su voz es solo
  respiración y resoplidos (la voz propia se define cuando haya más especies).

## 10. Aprendido con la especie 2 (Grieta)

- El constructor apoya en el suelo la pieza **más baja**: si la cola en reposo baja más que las patas, la
  criatura queda flotando. La curva de la cola en reposo tiene que terminar a la altura de los pies
  (Grieta: Tail1 0°, las demás 5°).
- Los rojos también se aclaran con la luz de Roblox (se veían salmón): usar rampas más oscuras que la
  referencia, igual que pasó con el rosa de Musgo.
- Una pieza que la animación no conoce (pétalos de la boca) necesita su propio bloque en el animador.
  Los ataques de cada especie van en `SpeciesStats` (`primary`, `secondary`, `frontAttack`); los
  controles, la guía y la IA los leen de ahí.
- Piezas en anillo (pétalos, dientes): la orientación radial va en el C0 (`rot=(0, 0, -ángulo)`) y la
  inclinación hacia adelante se anima con `Transform`; con ángulos Euler en el C0 no se puede componer
  bien "girar en el anillo y después inclinar".
- Rojo: si Studio no recibe los cambios aunque el plugin diga conectado, el servidor de Rojo quedó
  trabado. Levantar otro con `rojo serve --port 34873` y pedirle a Lucas que cambie el puerto en el
  plugin.
- El zoo es una lista `PENS` en `ZooBuilder`: especie nueva = una entrada más.
- Salto hacia adelante: el Humanoid frena lo horizontal en el suelo **y en el aire** si no hay tecla
  apretada. Un empujón suelto no sirve (avanzaba ~1 stud): hay que mantener la velocidad hacia
  adelante durante el vuelo (`leapUntil` en CreatureControls). `jumpForward` por especie.
- Piezas decorativas sin animar (cintura, nuca de la cabeza, dientes) se pueden agregar libremente;
  la animación solo mira los nombres que conoce.

## 11. ERROR GRAVE con Grieta: la hice cuadrúpeda y era BÍPEDA

- Antes de modelar, **contar las patas en TODAS las vistas** (frente, atrás, arriba, perfil) y escribirlo
  ("frente: 2 patas, atrás: 2, arriba: 2 → bípeda"). En el perfil, un muslo inclinado + caña + pie se
  puede confundir con dos patas: el frente y la espalda mandan.
- Confirmarle a Lucas la lectura de la planilla (cantidad de patas, partes) ANTES de modelar.
- El animador ya soporta bípedas: patas `LegBU/LegBL` + `L/R` sin delanteras → `self.biped`. Camina
  alternando, el galope también alterna, el terreno usa un rayo extra adelante para la pendiente, y
  excava con el hocico (baja el pecho y la cabeza). El pie es una pieza hija de la caña, al ras de su base.
- Para capturas en Play con la criatura del jugador: la cabeza sigue a la cámara. Sacar el atributo
  `Jugador` del modelo en el cliente para que mire adelante.
- Patas dobladas en reposo (muslo adelante, caña atrás, como Grieta): se pueden, siempre que el
  **tobillo quede justo debajo de la cadera** (calcular los ángulos: rodilla adelante = largo_muslo·sen(θ1),
  y la caña vuelve lo mismo atrás). El animador mide a, b y D0 (cadera-tobillo) y gira respecto del reposo.
- Pie aparte (pieza `Foot` hija de la caña, al ras del tobillo): el animador lo mantiene plano. Sin eso, el pie
  gira con la caña y la punta o el talón se hunden en el suelo (pasaba 0.23 studs).
- Comparar las patas con la planilla de cerca (captura con zoom) antes de dar el modelo por bueno.
- Comparar con una imagen lado a lado (planilla | captura en Play de perfil con FieldOfView 30, cabeza a
  la izquierda como la planilla) armada con ffmpeg `hstack`, y corregir hasta que coincida: posición del
  muslo a lo largo del cuerpo (Grieta: al centro), altura del cuerpo, altura de la cabeza, curva de la cola.
- No agregar piezas que no están en la planilla (los "hombros" de Grieta parecían brazos: Lucas no los quería).
- Tamaño de especie: `"scale"` en la definición (tools/creatures.py) escala medidas, articulaciones y
  pivotes antes de pintar (misma densidad de píxeles). Grieta = 0.6 (la mitad de Musgo). `babySize` define
  cuánto más chica es la cría (Grieta 0.65: poca diferencia entre etapas; Musgo 0.38).
- El constructor y el animador apoyan la criatura sobre las patas (Leg/Foot/Toe/Claw/Paw) si las tiene:
  una cabeza o boca grande de cría quedaba más baja que los pies y la dejaba flotando.

## 12. Patas de raptor (digitígradas): rodilla "al revés"
- Lucas rechazó la pata de ave con el pie plano ("parece un pato"). Para un cazador bípedo usar
  patas de **velociraptor**: muslo grande y ancho hacia adelante, caña larga hacia atrás, **metatarso**
  hacia adelante con el talón levantado (esa es la articulación que se ve "al revés") y solo los dedos
  en el piso. Dedos poco abiertos (~18°); un abanico ancho y plano se ve como pata de pato.
- Piezas: `LegBU` (muslo) → `LegBL` (caña) → `LegBM` (metatarso) → `Foot` (base de los dedos) → `Toe*`.
  El animador detecta `LegBM` solo.
- **Pantógrafo**: el metatarso va paralelo al muslo en reposo y el animador lo mantiene así
  (transform del metatarso = -rodilla). Entonces la pata se resuelve con el mismo IK de dos tramos:
  a = muslo + metatarso, b = caña. La base del metatarso tiene que quedar **justo debajo de la
  cadera** (muslo·sen(a1) + metatarso·sen(a1) = caña·sen(a2)).
- En el paso el tobillo se cierra (talón arriba) y los dedos cuelgan: tres articulaciones visibles.
- Acostada: muslo a 45° adelante, caña acostada hacia atrás y metatarso plano hacia adelante; los
  ángulos se calculan a partir del reposo, no van a mano.
- Cría: patas largas desde chica (babyScale de las patas > 1).

## 13. Pulido final de Grieta (lo que aplica a cualquier especie)
- **Cola = continuación del torso**: el primer bloque casi del grosor de la cadera y centrado con ella;
  toda la cola con el mismo babyScale de grosor que el cuerpo (en crías solo más corta, ej. (1, 1, 0.7)).
  Si cada bloque achica distinto, en alguna edad la cola parece una pieza aparte.
- **Velocidades**: `SpeciesStats.speedScale(age)` (cría 55%) para moverse; `ageScale` solo para vida y
  daño. El paso/trote/galope sale de las velocidades de la especie y etapa, no del largo de pata.
- **Sigilo**: `crouch` en stats habilita la C; el servidor pone el atributo `Agazapado` (la visión
  nocturna futura lo usa para marcarla menos).
- **Medir, no mirar**: temblor = segunda diferencia de la altura del cuerpo relativa a la Root;
  cadencia = cambios de signo de la cadera; cola/cabeza contra el piso = esquinas vs rayo al suelo.
  Probar con copias sin IA movidas por el servidor en línea recta (y excluir la copia del rayo de piso).
- Studio en segundo plano corre a ~15 fps: el sube y baja normal parece temblor. Mirar la curva.
- Lucas pidió pocas capturas: verificar con números y mandar una sola al final.

## 14. Aprendido con la especie 3 (Hermitaño, patas de cangrejo)
- Patas de cangrejo (`Leg<n>A/B/C` + `L/R`, 3 falanges) y pinzas (`ClawA/ClawB/ClawHand/ClawFinger`) usan
  `CrabAnimator.luau`, no el animador de cuadrúpedos: `CreatureAnimation` elige por la pieza `Leg1AL`.
- Marcha en trípodes alternados (L1-R2-L3 / R1-L2-R3): cada pie queda clavado en el mundo y su trípode da
  el paso cuando se aleja del lugar de reposo; el paso cae adelantado según la velocidad. Umbral y
  duración crecen con el tamaño: los grandes dan pasos más largos y lentos.
- En `tools/creatures.py`, `limb()` arma una cadena de falanges a partir de direcciones (más fácil que
  adivinar ángulos Euler); `mirrored()` espeja bien cualquier giro XYZ invirtiendo Y y Z.
- **Bug**: si el Transform del cuerpo ya lleva el desfase Root→posición suavizada, el CFrame del cuerpo
  es `root.CFrame * C0 * Transform * C1⁻¹`, NO `vis2 * ...` (se aplicaba dos veces: los pies patinaban 1 stud).
- **Bug**: los rayos al suelo tienen que excluir también al propio modelo aunque no tenga el tag (copias
  de prueba): pisaban sobre su propio caparazón.
- **Bug**: el desenterrarse se reiniciaba solo si se cortaba por tiempo; termina cuando el cuerpo llegó arriba.
- Enterrarse = `Postura "Enterrado"` (Z, `stats.burrow`): reemplaza acostarse/dormir, no recibe daño
  (`CreatureCombat`), `stats.armor` reduce el daño recibido, y la IA se entierra en vez de huir.
- `stats.sizeRange`: cada individuo nace con un tamaño al azar (`SpeciesStats.randomSize`).
- Verdes con la luz de Roblox: el verde sube ~1.65x y el azul ~2x. Rampas oscuras tirando a oliva.
- Caparazón redondo visto de arriba: 4 cajas en cruz por capa (con 2 se ve cuadrado).
- Si `screen_capture` de Studio no responde (pantalla bloqueada), `tools/render_species.py` renderiza el
  modelo exportado (geometría y atlas reales, sin la luz de Roblox) en frente, perfil, arriba y 3/4.
- En modo edición los Motor6D no aplican `Transform`: las pruebas de animación van en Play, con una copia
  sin el tag `Creature` movida desde el cliente.
- **Bug**: los dos trípodes arrancaban el paso en el mismo cuadro (las 6 patas en el aire): al lanzar un
  trípode hay que descontarlo de los apoyados antes de mirar el otro.
- La pata en reposo tiene que quedar doblada (~65% de su largo hasta el pie): casi estirada no le queda
  alcance y el pie se queda atrás. El paso dura menos cuanto más rápido va (`0.6 * umbral / velocidad`).
- Jugador cangrejo: el "en el aire" sale del estado del Humanoid. El constructor tiene que apoyar sobre
  las patas (`Leg1AL`); si no, apoyaba la pinza y las patas quedaban flotando.
- `speedScale(edad, tamaño)`: con `sizeRange` los más grandes van más rápido (raíz del tamaño).
- Grises de piedra con la luz de Roblox: casi neutros con un toque cálido (tirarlos a marrón los dejaba rosados).
- Nube al enterrarse/desenterrarse (`NubeTierra` en `CreatureFX`): anillo de emisores justo en el borde
  del caparazón (en el centro el caparazón la tapa), puffs grandes (0.75 del radio) que suben con
  velocidad 1.5–3.5 y Drag 2: queda baja (~2 studs) pero espesa. Con aceleración hacia abajo quedaba una
  línea fina en el piso. La tierra se oscurece un 30% (con la luz se ve anaranjada).
- **Bug (temblor al caminar)**: la altura del cuerpo salía de los pies y, al despegar, la pata pasaba de
  golpe de su altura a la del destino; además cada pisada daba un rebote poco amortiguado. Ahora la altura
  de la pata en el aire se interpola, los resortes del cuerpo van a 3 Hz y el rebote es crítico.
- Medir temblor bien: animar en `PreSimulation` y leer posiciones en `PostSimulation`. Leyendo después de
  `task.wait()` la pieza está desfasada un cuadro de la Root y da aceleraciones falsas enormes.
- Enterrarse: patas adentro en 0.6 s, se hunde con resorte 0.55 Hz y al final se acomoda meciéndose ~2 s.
  Mientras se entierra solo salta tierra (sin pasto ni polvo claro: se veían manchones blancos).

## 15. Blockbench (instalado, 5.2.2)
- `uv run --with pillow --with numpy tools/blockbench.py export <Especie>` arma
  `assets/blockbench/<Especie>.bbmodel` (1 stud = 4 px, cada pieza un grupo con el origen en su
  articulación y el cubo con el giro horneado, textura = el atlas). Se abre y se edita en Blockbench.
- `... import <Especie>` lee lo editado y deja `<Especie>.override.json` (geometría por pieza) y
  `<Especie>_pintado.png`. `tools/creatures.py` los aplica encima de la definición al exportar. Mientras
  exista el override, cambiar esa geometría en Python no tiene efecto: borrarlo o seguir en Blockbench.
- La textura pintada solo se usa si el atlas no cambió de tamaño (si cambian medidas, se reempaqueta).
- Ida y vuelta sin editar: error máximo 0.00006 studs. No renombrar ni re-emparentar grupos (la
  animación busca las piezas por nombre).
- `skin.bevel`: borde de luz arriba/izquierda y sombra abajo/derecha en cada cara (bloque tallado).

## 16. Coletazo cargado y ajustes de marcha del Hermitaño
- Coletazo (todas las especies con cola): mientras dura, la cola no se pone rígida por correr (le comía el
  giro). Cargado: si `primary == "Coletazo"`, mantener clic izquierdo envía `CargaColetazo`; al soltar,
  `Coletazo` con atributo `Carga` (0..1, lo mide el servidor, hasta 1 s). Animador: arranca desde la pose
  cargada, ×(1+0.45c) de amplitud y ×(1+0.4c) de velocidad; combate: +60% daño, +25% alcance, y el
  impacto se adelanta con la misma cuenta. Se suelta solo a los 2 s. Cargando, camina a la mitad.
- Medido (Musgo adulto, ángulo de la punta de la cola): quieto 69°, moviéndose 65°, cargado 82°/79°.
- Cangrejo: paso mínimo 0.2 s (más corto se veía temblor a 15–30 fps); si un pie quedó muy lejos y ya hay
  3 patas en el aire, patina hacia su lugar (giro brusco sin levantar todas las patas).

## 17. Ronda 3 del Hermitaño (lo que NO funcionó y por qué)
- Marcha "en onda" (1–2 patas en el aire, sin vecinas): con velocidades de juego no alcanza la capacidad
  de pasos (6·v/zancada pasos por segundo) y los pies quedan atrás: se estiraban y se cruzaban. Se
  volvió a trípodes alternados.
- Arrastrar los pies hacia su lugar cuando no podían pisar: a Lucas se le veían las patas "bugeadas". Se
  sacó. En su lugar, girando fuerte (>1.2 rad/s) los pies apoyados giran con el cuerpo hasta un 90%
  (pivotea sobre ellos) y los pasos sueltos solo salen si hay menos de 3 patas en el aire.
- Medido: caminar/girar/correr y vuelta de 180° en 0.8 s: nunca más de 3 patas en el aire.
- Rodilla: el plano de cada pata gira como mucho 0.7 rad respecto de su abanico de reposo (si el pie se
  iba muy adelante o atrás, la rodilla saltaba al otro lado y las patas parecían cruzarse).
- `youngSpeed` por especie: cría del Hermitaño al 35% (con el 55% general iba casi a medio largo de
  cuerpo por segundo y los pasos se veían frenéticos). Adulto: camina 2.5, corre 5.
- Coletazo (todas las especies): un toque, cola derecha y horizontal (se descuenta la caída de reposo)
  y casi sin inercia del cuerpo durante el golpe: quieto ~70–80°, moviéndose ~64°. Sin carga.
- Sin partículas al correr ni al frenar (atravesaban al personaje).
- Musgo: paso caminar→trote→galope suavizado (resorte 3 Hz). Medido pie delantero bajo el piso:
  arrancando -0.28, frenando -0.27, galopando estable -0.6 studs (pendiente).

## 18. Aprendido con la especie 4 (Vigía, jirafa de cuello largo)
- Cuello de 4 tramos (`Neck1..Neck4` + `Head`): el animador lo detecta como "largo" (5 piezas o más). El
  cuello hace el 80% del giro de mirar y la cabeza el 20%. Comer y el mazazo giran el cuello **desde la
  base** (80% en `Neck1`): repartido en todos los tramos el cuello se enroscaba y la cabeza quedaba a 4
  studs del pasto. La cabeza compensa para no quedar mirando hacia atrás.
- Ataques nuevos: `Mazazo` (cabeza atrás y arriba, se para apenas en las traseras y la descarga adelante y
  abajo; alcance 1.5 cuerpos) y `Pisoton` (se para en las traseras con las delanteras recogidas y las
  baja de golpe; evento `Caida` en los pies). `act.rear` levanta el pecho y recoge las delanteras.
- Patas traseras de ciervo: el mismo pantógrafo de Grieta (muslo y metatarso paralelos a 20°).
- **Bug (todas)**: al frenar sobre una pendiente el pie se clavaba donde estaba, en el aire o bajo tierra
  (hasta 1.8 studs con patas largas). Ahora el pie apoyado busca el suelo con un rayo.
- **Nuevo (todas)**: quieta, acomoda de a un pie los que quedaron lejos de la cadera (>15% del largo) con un
  paso corto de 0.4 s, en vertical bajo la cadera (no perpendicular al cuerpo: en las lomas se abrían).
- Acostada con patas largas: el muslo va casi horizontal (si no, rodilla y caña atravesaban el piso 1 stud).
  Dormida no baja el cuerpo (se recuesta de costado y la esquina de la panza entraba 0.85).
- **Bug (zoo)**: con un solo `task.wait()` los rayos a veces no veían el terreno nuevo y las criaturas
  quedaban enterradas en las lomas (la IA guardaba ese `hover` negativo para siempre). Ahora espera 5
  cuadros y la IA nunca usa `hover` < 0.
- Para probar una IA quieta: sacarle el tag `Creature`, poner `IA = nil` y `Accion = nil`, y volver a
  ponerle el tag (si queda una `Accion` puesta, no acomoda los pies).
- Medido: comer, cabeza a 0.6 del pasto; mazazo, cabeza a 0.55 del suelo y 11 studs adelante; pisotón,
  delanteras a 3 studs; acostada y dormida sin atravesar el piso (salvo ~0.5 un instante al bajar).
- **Comparar lado a lado con la planilla ANTES de dar la especie por buena** (lo pide la skill de especies y
  me lo salteé): la primera Vigía tenía el cuerpo grande y las patas cortas. Corregido: vientre a 7.65,
  cuello más fino, cola en abanico hacia atrás, menos manchas, garrón suave (10°).
- **Bug (Grieta y Vigía)**: con el muslo girado en el C0 (pantógrafo), el pie apoyado se apuntaba con el -Y
  de la articulación, que no es la dirección cadera-tobillo: quieta, el pie quedaba 20-35° atrás (2.9 studs
  en la Vigía). Ahora cada pata guarda `restDir` (cadera -> tobillo en reposo) y el IK apunta eso.
- El cuello levanta la cabeza si cualquier cosa que cuelga de ella (hocico, lóbulos, antenas y sus bolitas)
  toca el piso, también durante los ataques. En el mazazo la cabeza compensa (pega con la frente); sin eso
  las bolitas de las antenas entraban 2.6 studs en las lomas.

## 19. Pinzas del Hermitaño en L (2026-11-29)
- Pedido de Lucas: más chicas, en L, el brazo hacia afuera y arriba y el antebrazo con la mano bajando en
  diagonal casi perpendiculares al piso, sin tocarlo. Medido: la punta más baja queda a 0.2-0.4 studs del
  piso quieta, caminando, comiendo, en el pinzazo y en el empujón (antes -1.0 a -1.2 en las lomas).
- `CrabAnimator`: la punta de la mano nunca baja de (largo de las pinzas + 0.2·S) sobre el piso (rayo por
  cuadro); enterrándose no se aplica. En el empujón la mano baja menos (-0.2·S).
- Cuidado con `sed` sobre `Textures.luau`: `Hermitano = ` también matchea `HuevoHermitano = `.
- **Bug (todas las de cuello)**: mirar a los costados giraba cada tramo alrededor de su propio eje Y; con el
  cuello inclinado (Musgo 38°, Vigía casi vertical) la cabeza se ladeaba hasta 34°. Ahora cada tramo gira
  alrededor de la vertical del mundo vista desde su articulación (calculada en vivo, con el cuerpo y los
  tramos anteriores ya puestos). Medido con la cámara a 40° y 70°: la cabeza se ladea lo mismo que el
  cuerpo (±1.4°), nada más.
- Vigía sin cabeza, ojos ni boca (pedido de Lucas): la "cabeza" es un cuerno que cruza de lado a lado, recto
  de frente y curvado hacia atrás visto desde arriba. La pieza del centro sigue llamándose `Head` (la
  animación la busca así) y los brazos del cuerno son `LobeA/B/C`. Comiendo baja el cuello más (-3.05) para
  que el cuerno llegue al pasto: lo más bajo queda a 0.35 del piso.

## 20. Correcciones del 30/11 (aplican a todas las especies)
- **Bug grave (pinzas del Hermitaño)**: el hombro se calculaba como `bodyCF * ClawA.C0`, pero `ClawA`
  cuelga del pecho, no del anca: quedaba ~3 studs atrás y el IK tiraba el brazo hacia adelante (por eso
  nunca salían como el dibujo). Ahora el hombro sale de `ClawA.Part0.CFrame * C0` y el codo dobla hacia
  el lado del reposo (`pole`), no "hacia arriba". Forma nueva: primera falange baja un poco hacia afuera,
  la pinza (lo más grande) vuelve hacia adentro y abajo y se parte en dos en la punta.
- Pinzas contra el piso: se controlan tres puntos (muñeca, punta de la mano y punta de las pinzas
  siguiendo la dirección de la mano) con medio grosor de la mano; si alguno queda abajo, sube la mano. En
  el empujón la mano se recoge sin cambiar de forma (apuntándola atrás las pinzas giraban y se clavaban).
  Medido: -0.04 a +0.34 (comer toca apenas el piso: -0.19, agarra la comida).
- **Pasos (cuadrúpedas)**: en el vuelo la pata se acorta con IK (el pie sube derecho bajo la cadera) en
  vez de solo doblar la rodilla, y el vaivén adelante-atrás es 22% menor. Vigía: el pie trasero se iba
  0.60-0.75 largos de pata hacia atrás; ahora 0.38-0.48.
- **Giros bruscos**: el jugador gira el cuerpo con retraso (el Humanoid se da vuelta de golpe) y en todas
  el pecho (+45% de lo que falta girar) y la cabeza (+50%) van primero. Medido en una vuelta de 180°: el
  pecho va 40° adelante del anca y el cuerpo termina de girar en ~0.6 s.
- Vigía: galope con el cuello que bombea con cada tranco; 4 colas de crin (`Cola<k>_<i>`, cadenas
  colgantes con fase propia) que salen de arriba de la cadera, suben y caen como un caballo árabe; el
  cuerno es lo primero que crece (babyScale 2.0: en la cría mide 5 veces el ancho del cuerpo).
- **Cercos**: la caja de colisión de una criatura jugable está a la altura del cuerpo y las patas no
  chocan: la Vigía pasaba por arriba del cerco y las chicas se trababan en los travesaños. Cada lado del
  corral tiene una pared invisible de 40 studs (`ParedCerco`, CanQuery false para que los rayos de
  pisada no la vean). La IA mira obstáculos a la altura del travesaño (2.25), no a 1 stud (pasaba
  entre los postes y atravesaba el cerco).

## 21. Correcciones del 30/11 (2)
- **Patinaje al girar**: girando (más de ~0.4 rad/s) el pie apoyado queda fijo en el mundo desde que toca
  hasta que despega (`stPlant`, IK como el de quieta). En línea recta no se fija: la cadencia ya no patina y
  fijarlo daba tirones. Ojo: las piezas todavía están donde las dejó el cuadro anterior, así que la cadera
  se adelanta lo que se movió la criatura (`advance`); sin eso el pie "fijo" se movía a la velocidad del
  cuerpo. Medido en prueba controlada (girando 1.5 rad/s): Grieta 3.5 → 1.0 studs/s, Musgo 4.2 → 2.1.
- **Medir sin trampas**: las criaturas lejos de la cámara no se animan (quedan congeladas): para medir,
  acercar al jugador. Prueba controlada = sacar la IA y mover la Root desde el cliente (recto y girando).
- `restPose = "Sentada"` (stats): descansa y duerme sentada como un caballo. Se calcula al crear: delanteras
  estiradas e inclinadas 46°, anca a 1.6 + medio cuerpo del piso, cuerpo levantado ~59° adelante (gira
  alrededor del anca). Las patas van con IK a su lugar de sentada (las traseras plegadas con el pie un poco
  adelante de la cadera), pasando de donde estaban a ese lugar con el mismo resorte lento (~2 s, sin
  saltos). Durmiendo sentada: cuello un poco abajo y la cabeza colgando; no se recuesta de costado.
- Colas de crin: sin inercia de "barba" (se acumulaba tramo a tramo y al correr la cola se enroscaba por
  arriba hacia adelante: los bulbos quedaban 2.7 studs DELANTE del anca). Corriendo se estiran hacia atrás
  deshaciendo su curva de reposo (bulbos de 5.5 a 7.2 studs detrás); se mecen con onda propia y se abren
  al girar; si tocan el piso se levantan; sentada, la primera compensa la inclinación del anca.
- Hermitaño: hombros en x 2.9 y todo el brazo girado 20° hacia adelante alrededor del hombro (en
  `creatures.py`, `fwd20` rota cada dirección del `limb`).

## 22. Correcciones 4 (03/12): IA por temperamento, ragdoll y rendimiento
- **Temperamento** (`SpeciesStats.ai.style`): toda especie nueva elige uno. `Territorial` (defiende zona,
  crías y familia: avisa encarando y después carga; las de cola dan cabezazo y giran para el coletazo),
  `Jauria` (caza en manada: acecho agazapada → ráfaga → repliegue → rodeo con amagues de a una → ráfaga),
  `Enterrador` (se entierra ante el peligro y sale tras ~7 s sin peligro; descansar es quedarse quieto, NO
  enterrarse: si no, entra y sale todo el tiempo) y `Manso` (devuelve un golpe y la manada escapa junta).
- **Golpes**: `CreatureCombat.reaches` mide contra la caja del rival (punto más cercano), no contra su
  centro. La IA usa la misma función para decidir si ya está a tiro: si mide distinto que el combate, la IA
  tira golpes que no pegan o no tira nunca (pasaba con criaturas grandes).
- **Ragdoll** (`server/Creatures/Ragdoll.luau`): se aflojan por nombre `Leg*`, `Foot*`, `Neck<n>`, `Head`,
  `HeadBack`, `Tail<n>`, `Chest`, `Spine`, `Claw[AB][LR]`; el resto queda soldado. Una especie nueva con esos
  nombres ya tiene ragdoll. A los 4.5 s se ancla todo (el cadáver no cuesta física).
- **Rendimiento**: las piezas de menos de 0.9 studs no proyectan sombra; ninguna pieza tiene CanTouch ni
  CanQuery. El cliente anima por distancia (cada 1/2/4/8 cuadros, fuera de pantalla cada 12) y lejos (130+)
  saca las texturas. El servidor mueve las Root con un solo `BulkMoveTo`, no escribe la CFrame si está quieta
  y no pone atributos por cuadro (cada atributo que cambia viaja a todos los clientes).
- **Comer y beber**: la cabeza se baja hasta tocar el pasto o el agua midiendo cuánto falta (`eatDip`), no
  con un ángulo fijo: cada especie tiene otro cuello.

## 23. Aprendido con la especie 5 (Picón, 03/12)
- **Parada en idle y en cuatro al caminar** (`SpeciesStats.idleUpright`): el animador sostiene la pose de
  "encabritarse" (`self.rear`) con un resorte cuando está quieta, sin acción, sin comer ni descansar; el cuerpo
  se levanta 0.7 rad por unidad (las demás 0.42), los brazos van abajo-adelante y la cola compensa para no
  clavarse en el piso. No hace falta otra animación.
- **Nado** (`shared/Creatures/Swim.luau`): cada máquina decide sola con el terreno (rayo de agua + rayo de
  fondo), con histéresis por modelo: no se replica nada. El jugador nada subiendo la `HipHeight` (el Humanoid
  sigue "parado" en el fondo, `HipBase` guarda la de tierra); la IA pone la Root a la altura de flote; el
  animador pone la pose. Necesita los atributos `AlturaCuerpo`/`AltoCuerpo` (los pone CreatureBuilder y los
  actualiza CreatureBody.regrow al crecer). Estilos: `Cocodrilo` (patas pegadas, serpentea, espalda y media
  cabeza afuera) y `Remo` (patalea, medio cuerpo hundido, cabeza afuera). Sin `swim` camina por el fondo.
- La altura de la cabeza nadando se mide (como `eatDip`): el cuello sube/baja hasta dejar la cabeza a la
  altura justa del agua. Con un ángulo fijo cada especie quedaba distinta.
- **Picazo** (mordida de costado): `ActionOut.headRoll` gira la cabeza sobre su eje y `ActionOut.jaw` abre la
  mandíbula (pieza `Jaw` colgando de la cabeza con pivote atrás). Ojos con párpados (`Eye*`/`Lid*`): el
  animador alterna la transparencia al dormir (también flotando) o morir.
- **Pieza que apunta hacia atrás** (cresta): rotación X positiva baja la punta. Usar negativa para levantarla.
- **Zoo sin cercos**: la IA de las que no nadan elige destinos lejos del agua honda (`openSpot` con
  `Swim.probe`); las de agua (`ai.water`) pasean por el lago (Bebedero con atributo `Lago`).
- En el sandbox de la nube no se puede correr `luau-analyze` ni procesos en segundo plano en la PC de Lucas
  (modo automático): el servidor http para subir texturas lo arranca Lucas.
- **Correcciones de Picón (03/12 noche)**: (1) pararse/encabritarse gira el cuerpo sobre las caderas
  traseras (`backHip`), no sobre el centro: si no, las caderas se corren y los pies "caminan" en el lugar;
  las traseras descuentan ese giro (`rearPitch`) para quedar verticales. (2) Pies sin metatarso ruedan
  (despegan con la punta, entran de talón): con el pie siempre plano parecen placas. (3) Delanteras
  recogidas al echarse (`lieTuck`): el pie se queda en el piso y se corre bajo el hombro mientras baja el
  pecho; la pose exacta recién al final (antes se doblaban en el aire, tiesas). (4) Nadando la cabeza se
  nivela midiendo hocico vs. cabeza. (5) La profundidad de salida del agua = la de entrada (histéresis mínima).
- **Correcciones de Picón (04/12)**: (1) el pie aparte (`leg.foot`) también descuenta `rearPitch`: si no,
  queda paralelo al cuerpo inclinado y con la punta clavada en el piso. (2) La mirada del jugador
  (`atan2` del giro de la cámara) salta de +180° a -180° con la cámara atrás: mantener el lado anterior
  cuando |giro| > 2.3 (en el animador y en el atributo `Mirar` del cliente), si no la cabeza tiembla de un
  lado al otro. (3) Echada/dormida en el agua: `floatRest` (0,5 / 1) baja la cabeza al ras del agua, no
  sigue la cámara y, dormida, casi no se mece ni patalea. (4) Pestañeo: el párpado tapa el ojo 0,15 s cada
  3-6 s. (5) El zoo tiene una sola agua (el lago del centro); `waterSpot` mide la distancia a la orilla,
  no al centro. (6) El ajuste de altura de la cabeza nadando (`swimNeck`) va sólo a los tramos del cuello: repartido
  con la cabeza (que se nivela aparte) no alcanzaba y Picón nadaba con la cabeza 3 studs arriba del agua.
- **Correcciones de Picón (04/12, 2)**: (1) Delanteras como brazos (espinosaurio): `armElbow` en
  SpeciesStats invierte la IK (`legIK` devuelve -cadera, -rodilla) y el codo queda atrás; echada, el
  antebrazo apoya adelante (esfinge). (2) Nunca `sin(t * frecuencia)` con una frecuencia que cambia: con `t`
  grande la fase salta y la criatura tiembla; acumular la fase (`bobPh += dt * f`). (3) Nadando, la rigidez
  de correr de la cola no se suma a la del nado (la levantaba del agua). (4) Nadando sin pico (Vigía,
  Musgo), la cabeza vuelve a su inclinación de pie (`restHeadPitch`), si no miraba hacia abajo.
- **Mano de brazo (Picón, 04/12)**: la mano (`Paw`) de las patas `armElbow` usa la lógica del pie aparte
  (`leg.foot`): plana y rodando al caminar, colgando del antebrazo parada en dos patas. Con la mano fija al
  antebrazo, los dedos largos se clavaban en el piso o apuntaban arriba al caminar. Cambiar piezas del
  modelo cambia el atlas: hay que volver a subirlo (si no, las texturas se ven mezcladas).
