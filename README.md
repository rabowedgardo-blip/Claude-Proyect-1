# Robot EMA 9/21 + ADX 14 para MetaTrader 5

Expert Advisor (`MQL5/Experts/EMA_ADX_Robot.mq5`) que opera **XAUUSD** y **EURUSD** en **M5** desde un solo gráfico.

## Reglas de la estrategia

| | Condición |
|---|---|
| **Compra** | EMA 9 cruza **por encima** de EMA 21, ADX 14 > 26 y +DI > -DI |
| **Venta** | EMA 9 cruza **por debajo** de EMA 21, ADX 14 > 26 y -DI > +DI |
| **Filtro** | Sin ADX > 26 no se abre nada |
| **Tendencia** | Compras solo si la última vela H1 cerró por encima de la EMA 50 de H1; ventas solo si cerró por debajo (desactivable) |
| **SL / TP** | 2 × ATR(14) / 1,5 × ATR(14) (configurable) |
| **Protección** | Si la pérdida llega al 30 % del saldo de referencia, cierra todo y se bloquea |
| **Historial** | CSV con cada señal, apertura, cierre, error y parada |

Las señales se calculan **con la vela ya cerrada**, así que no repintan. Hay como máximo una posición por símbolo; si llega la señal contraria, la posición se cierra y se abre la nueva (desactivable).

## Instalación

1. En MT5: **Archivo → Abrir carpeta de datos**.
2. Copia `EMA_ADX_Robot.mq5` en `MQL5/Experts/`.
3. Ábrelo con MetaEditor (F4) y pulsa **Compilar** (F7).
4. En MT5, arrastra el robot a **un** gráfico (cualquiera, por ejemplo XAUUSD M5). Él solo opera los dos símbolos.
5. Activa **Trading algorítmico** en la barra superior y "Permitir trading algorítmico" en la pestaña Común del EA.

Si tu bróker usa sufijos (`XAUUSD.m`, `EURUSDm`, `GOLD`...), el robot busca automáticamente el símbolo que empiece por el nombre indicado. Si tu bróker llama al oro `GOLD`, escribe `GOLD,EURUSD` en el parámetro *Símbolos*.

## Parámetros

| Parámetro | Defecto | Notas |
|---|---|---|
| Símbolos | `XAUUSD,EURUSD` | Separados por coma |
| Temporalidad | M5 | |
| EMA rápida / lenta | 9 / 21 | |
| Periodo ADX / ADX mínimo | 14 / 26 | |
| Filtro de tendencia | Sí, EMA 50 en H1 | Temporalidad y periodo configurables |
| Unidad de SL/TP | Multiplicador de ATR | También: % del precio o pips |
| Stop Loss / Take Profit | 2 / 1,5 | En la unidad elegida |
| Cálculo del lote | Lote fijo 0,01 | O % de riesgo por operación (calcula el lote con la distancia del SL) |
| Pérdida máxima total | 30 % | Medida sobre el **equity** (incluye pérdidas abiertas) |
| Reiniciar referencia | false | Ponlo en `true` una vez para desbloquear tras una parada y fijar el saldo actual como nueva referencia |
| Spread máximo | 0 (sin filtro) | En puntos |
| Filtro de horario | desactivado (8-20 h) | Hora del servidor; solo bloquea entradas nuevas |
| Cerrar con señal contraria | true | |
| Número mágico | 909021 | Distingue las operaciones del robot |

### Sobre el corte del 30 %

Al arrancar por primera vez, el robot guarda el saldo actual como **saldo de referencia** (en una variable global del terminal, así se conserva aunque reinicies MT5). Si el equity cae un 30 % por debajo de esa referencia: cierra todas sus posiciones, registra `STOP_PERDIDA_MAX`, lanza una alerta y no vuelve a operar hasta que pongas *Reiniciar referencia* = `true`.

## Historial de actividad

Archivo `EMA_ADX_historial.csv` en `MQL5/Files/` (separador `;`, se abre directamente en Excel). Columnas: Fecha, Evento, Símbolo, Tipo, Lotes, Precio, SL, TP, Resultado, Balance, Equity, Detalle.

Eventos: `INICIO`, `SENAL`, `SENAL_DESCARTADA` (cruce sin ADX/DI, con el motivo), `APERTURA`, `CIERRE` (SL, TP, robot o manual, con el resultado), `FILTRO_SPREAD`, `ERROR`, `AVISO`, `STOP_PERDIDA_MAX`, `FIN`. Todo se ve también en la pestaña **Expertos** de MT5, y en el gráfico aparece un panel con la pérdida actual y el estado.

## Antes de usar dinero real

1. **Strategy Tester** (Ctrl+R): elige `EMA_ADX_Robot`, cualquier símbolo, M5, modelado "Cada tick basado en ticks reales", varios meses de datos.
2. Después, al menos unas semanas en **cuenta demo**.
3. Ten en cuenta que con SL 2×ATR y TP 1,5×ATR el beneficio por operación ganadora es menor que la pérdida por perdedora: la estrategia necesita acertar más del ~57 % de las veces para ser rentable (sin contar spread).

Este robot es una herramienta; no garantiza resultados. Opera con un riesgo que puedas permitirte perder.
