//+------------------------------------------------------------------+
//|                                              EMA_ADX_Robot.mq5   |
//|  Estrategia: cruce EMA 9 / EMA 21 filtrado por ADX 14 (+DI/-DI)  |
//|  Símbolos por defecto: XAUUSD y EURUSD, temporalidad M5          |
//|                                                                  |
//|  Reglas:                                                         |
//|   - Compra: EMA rápida cruza por encima de la lenta,             |
//|             ADX > umbral (26) y +DI > -DI                        |
//|   - Venta : EMA rápida cruza por debajo de la lenta,             |
//|             ADX > umbral (26) y -DI > +DI                        |
//|   - SL / TP configurables (por defecto 2 x ATR / 1,5 x ATR)      |
//|   - Se detiene y cierra todo si la pérdida (equity) alcanza el   |
//|     30 % del saldo de referencia                                 |
//|   - Historial de actividad en CSV (MQL5/Files)                   |
//|                                                                  |
//|  Las señales se evalúan solo con velas CERRADAS (sin repintado). |
//+------------------------------------------------------------------+
#property copyright "Robot EMA ADX"
#property version   "1.20"
#property description "Cruce EMA 9/21 + filtro ADX 14 con +DI/-DI. Multi-símbolo (XAUUSD, EURUSD)."
#property description "Corte de seguridad por pérdida máxima e historial CSV."

#include <Trade/Trade.mqh>

//--- Enumeraciones de configuración
enum ENUM_SLTP_MODE
  {
   SLTP_ATR     = 0,   // Multiplicador de ATR
   SLTP_PERCENT = 1,   // Porcentaje del precio de entrada
   SLTP_PIPS    = 2    // Pips
  };

enum ENUM_LOT_MODE
  {
   LOT_FIXED = 0,      // Lote fijo
   LOT_RISK  = 1       // % de riesgo sobre el equity
  };

//--- Parámetros de entrada
input group "=== Símbolos y temporalidad ==="
input string          InpSymbols          = "XAUUSD,EURUSD"; // Símbolos (separados por coma)
input ENUM_TIMEFRAMES InpTimeframe        = PERIOD_M5;       // Temporalidad

input group "=== Indicadores ==="
input int             InpFastEMA          = 9;               // EMA rápida
input int             InpSlowEMA          = 21;              // EMA lenta
input int             InpADXPeriod        = 14;              // Periodo ADX
input double          InpADXMin           = 26.0;            // ADX mínimo para operar

input group "=== Filtro de tendencia (temporalidad mayor) ==="
input bool            InpUseTrendFilter   = true;            // Operar solo a favor de la tendencia mayor
input ENUM_TIMEFRAMES InpTrendTF          = PERIOD_H1;       // Temporalidad de la tendencia
input int             InpTrendEMA         = 50;              // EMA de tendencia

input group "=== Stop Loss / Take Profit ==="
input ENUM_SLTP_MODE  InpSLTPMode         = SLTP_ATR;        // Unidad de SL/TP
input double          InpSL               = 2.0;             // Stop Loss
input double          InpTP               = 1.5;             // Take Profit
input int             InpATRPeriod        = 14;              // Periodo ATR (modo ATR)

input group "=== Tamaño de posición ==="
input ENUM_LOT_MODE   InpLotMode          = LOT_FIXED;       // Cálculo del lote
input double          InpFixedLot         = 0.01;            // Lote fijo
input double          InpRiskPercent      = 1.0;             // % de riesgo por operación (modo riesgo)

input group "=== Protección de la cuenta ==="
input double          InpMaxLossPercent   = 30.0;            // Pérdida máxima total (%) antes de detenerse
input bool            InpResetReference   = false;           // Reiniciar saldo de referencia y desbloquear
input int             InpMaxSpreadPoints  = 0;               // Spread máximo en puntos (0 = sin filtro)

input group "=== Filtro de horario (hora del servidor) ==="
input bool            InpUseHours         = false;           // Operar solo dentro del horario
input int             InpStartHour        = 8;               // Hora de inicio (0-23, incluida)
input int             InpEndHour          = 20;              // Hora de fin (0-23, excluida)

input group "=== Gestión ==="
input bool            InpCloseOnOpposite  = true;            // Cerrar posición si aparece señal contraria
input ulong           InpMagic            = 909021;          // Número mágico
input int             InpSlippagePoints   = 30;              // Desviación máxima (puntos)

input group "=== Historial ==="
input string          InpLogFile          = "EMA_ADX_historial.csv"; // Archivo de historial
input bool            InpLogCommonFolder  = false;           // Guardar en carpeta común de terminales

//--- Estado por símbolo
struct SymbolState
  {
   string   name;
   int      hFast;
   int      hSlow;
   int      hADX;
   int      hATR;
   int      hTrend;
   datetime lastBar;
  };

CTrade       g_trade;
SymbolState  g_syms[];
int          g_log        = INVALID_HANDLE;
double       g_refBalance = 0.0;
bool         g_halted     = false;
bool         g_warnedTrading = false;
string       g_gvRef;
string       g_gvHalt;

//+------------------------------------------------------------------+
//| Utilidades                                                       |
//+------------------------------------------------------------------+
string D(const double v, const int digits) { return DoubleToString(v, digits); }

int SymDigits(const string sym) { return (int)SymbolInfoInteger(sym, SYMBOL_DIGITS); }

//--- Escribe una línea en el historial y en el diario de Expertos
void LogEvent(const string event, const string sym, const string side,
              const double volume, const double price, const double sl,
              const double tp, const double profit, const string comment)
  {
   int dg = (sym == "") ? 5 : SymDigits(sym);
   string line = TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS) + " | " + event + " | " + sym +
                 " | " + side + " | " + comment;
   Print(line);

   if(g_log == INVALID_HANDLE)
      return;
   FileSeek(g_log, 0, SEEK_END);
   FileWrite(g_log,
             TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS),
             event, sym, side,
             (volume > 0 ? D(volume, 2) : ""),
             (price  > 0 ? D(price, dg) : ""),
             (sl     > 0 ? D(sl, dg)    : ""),
             (tp     > 0 ? D(tp, dg)    : ""),
             (profit != 0 ? D(profit, 2) : ""),
             D(AccountInfoDouble(ACCOUNT_BALANCE), 2),
             D(AccountInfoDouble(ACCOUNT_EQUITY), 2),
             comment);
   FileFlush(g_log);
  }

//--- Abre (o crea) el CSV de historial
bool OpenLog()
  {
   int flags = FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_SHARE_READ;
   if(InpLogCommonFolder)
      flags |= FILE_COMMON;
   g_log = FileOpen(InpLogFile, flags, ';');
   if(g_log == INVALID_HANDLE)
     {
      PrintFormat("No se pudo abrir el historial %s (error %d)", InpLogFile, GetLastError());
      return false;
     }
   if(FileSize(g_log) == 0)
      FileWrite(g_log, "Fecha", "Evento", "Simbolo", "Tipo", "Lotes", "Precio", "SL", "TP",
                "Resultado", "Balance", "Equity", "Detalle");
   FileSeek(g_log, 0, SEEK_END);
   return true;
  }

//--- Busca el símbolo exacto o una variante del bróker (p. ej. XAUUSD.m, EURUSDm)
string ResolveSymbol(string base)
  {
   StringTrimLeft(base);
   StringTrimRight(base);
   if(base == "")
      return "";
   if(SymbolInfoInteger(base, SYMBOL_DIGITS) > 0 || SymbolSelect(base, true))
     {
      SymbolSelect(base, true);
      return base;
     }
   int total = SymbolsTotal(false);
   for(int i = 0; i < total; i++)
     {
      string s = SymbolName(i, false);
      if(StringFind(s, base) == 0)
        {
         SymbolSelect(s, true);
         return s;
        }
     }
   return "";
  }

//--- Tamaño de pip: 10 puntos en cotizaciones de 3 o 5 decimales, si no 1 punto
double PipSize(const string sym)
  {
   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   int    dg    = SymDigits(sym);
   return (dg == 3 || dg == 5) ? point * 10.0 : point;
  }

double RoundToTick(const string sym, const double price)
  {
   double tick = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0)
      return NormalizeDouble(price, SymDigits(sym));
   return NormalizeDouble(MathRound(price / tick) * tick, SymDigits(sym));
  }

//--- Lote según el modo elegido, normalizado a los límites del bróker
double CalcLots(const string sym, const double slDist)
  {
   double vmin  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double step  = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   double lots  = InpFixedLot;

   if(InpLotMode == LOT_RISK && slDist > 0)
     {
      double riskMoney = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
      double tickSize  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      double tickValue = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tickValue <= 0)
         tickValue = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
      if(tickSize > 0 && tickValue > 0)
        {
         double lossPerLot = slDist / tickSize * tickValue;
         if(lossPerLot > 0)
            lots = riskMoney / lossPerLot;
        }
     }

   if(step > 0)
      lots = MathFloor(lots / step + 1e-9) * step;
   if(lots < vmin)
      lots = vmin;
   if(lots > vmax)
      lots = vmax;

   int volDigits = 0;
   if(step > 0)
      volDigits = (int)MathMax(0, MathCeil(-MathLog10(step) - 1e-9));
   return NormalizeDouble(lots, volDigits);
  }

//--- true si la hora del servidor está dentro del horario permitido
bool InTradingHours()
  {
   if(!InpUseHours || InpStartHour == InpEndHour)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(InpStartHour < InpEndHour)
      return dt.hour >= InpStartHour && dt.hour < InpEndHour;
   return dt.hour >= InpStartHour || dt.hour < InpEndHour;   // horario que cruza medianoche
  }

//--- Devuelve el ticket de la posición del robot en el símbolo (0 si no hay)
ulong FindPosition(const string sym, long &type)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      type = PositionGetInteger(POSITION_TYPE);
      return ticket;
     }
   return 0;
  }

void CloseAllPositions(const string reason)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      string sym = PositionGetString(POSITION_SYMBOL);
      g_trade.SetTypeFillingBySymbol(sym);
      if(!g_trade.PositionClose(ticket))
         LogEvent("ERROR", sym, "", 0, 0, 0, 0, 0,
                  StringFormat("No se pudo cerrar #%I64u (%s): %d %s", ticket, reason,
                               g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription()));
     }
  }

//+------------------------------------------------------------------+
//| Protección: pérdida máxima sobre el saldo de referencia          |
//+------------------------------------------------------------------+
void UpdateStatus()
  {
   double eq      = AccountInfoDouble(ACCOUNT_EQUITY);
   double lossPct = (g_refBalance > 0) ? (g_refBalance - eq) / g_refBalance * 100.0 : 0.0;
   string txt = StringFormat("Robot EMA %d/%d + ADX %d (> %.1f)\n"
                             "Saldo de referencia: %.2f | Equity: %.2f\n"
                             "Pérdida actual: %.2f %% (límite %.1f %%)\n"
                             "Estado: %s",
                             InpFastEMA, InpSlowEMA, InpADXPeriod, InpADXMin,
                             g_refBalance, eq, MathMax(0.0, lossPct), InpMaxLossPercent,
                             g_halted ? "DETENIDO por pérdida máxima" : "Operando");
   Comment(txt);
  }

bool CheckMaxLoss()
  {
   if(g_halted)
      return true;
   if(g_refBalance <= 0)
      return false;
   double eq      = AccountInfoDouble(ACCOUNT_EQUITY);
   double lossPct = (g_refBalance - eq) / g_refBalance * 100.0;
   if(lossPct >= InpMaxLossPercent)
     {
      g_halted = true;
      GlobalVariableSet(g_gvHalt, 1.0);
      LogEvent("STOP_PERDIDA_MAX", "", "", 0, 0, 0, 0, 0,
               StringFormat("Pérdida %.2f %% >= %.1f %% (referencia %.2f, equity %.2f). Se cierran posiciones y se detiene el robot.",
                            lossPct, InpMaxLossPercent, g_refBalance, eq));
      CloseAllPositions("pérdida máxima");
      Alert(StringFormat("Robot EMA/ADX DETENIDO: pérdida %.2f %% alcanzó el límite de %.1f %%", lossPct, InpMaxLossPercent));
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Apertura de operaciones                                          |
//+------------------------------------------------------------------+
void OpenTrade(const string sym, const bool isBuy, const double atr, const string why)
  {
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
     {
      if(!g_warnedTrading)
         LogEvent("AVISO", sym, "", 0, 0, 0, 0, 0, "Trading algorítmico desactivado en el terminal o en el EA");
      g_warnedTrading = true;
      return;
     }
   g_warnedTrading = false;

   if(SymbolInfoInteger(sym, SYMBOL_TRADE_MODE) == SYMBOL_TRADE_MODE_DISABLED)
     {
      LogEvent("AVISO", sym, "", 0, 0, 0, 0, 0, "El símbolo no permite operar");
      return;
     }

   MqlTick tick;
   if(!SymbolInfoTick(sym, tick))
     {
      LogEvent("ERROR", sym, "", 0, 0, 0, 0, 0, "Sin cotización disponible");
      return;
     }

   double point = SymbolInfoDouble(sym, SYMBOL_POINT);
   if(InpMaxSpreadPoints > 0 && point > 0)
     {
      double spreadPts = (tick.ask - tick.bid) / point;
      if(spreadPts > InpMaxSpreadPoints)
        {
         LogEvent("FILTRO_SPREAD", sym, isBuy ? "BUY" : "SELL", 0, 0, 0, 0, 0,
                  StringFormat("Spread %.0f > máximo %d puntos. Señal descartada.", spreadPts, InpMaxSpreadPoints));
         return;
        }
     }

   double price = isBuy ? tick.ask : tick.bid;
   double slDist = 0, tpDist = 0;
   switch(InpSLTPMode)
     {
      case SLTP_ATR:
         slDist = atr * InpSL;
         tpDist = atr * InpTP;
         break;
      case SLTP_PERCENT:
         slDist = price * InpSL / 100.0;
         tpDist = price * InpTP / 100.0;
         break;
      case SLTP_PIPS:
         slDist = InpSL * PipSize(sym);
         tpDist = InpTP * PipSize(sym);
         break;
     }

   //--- Respeta la distancia mínima de stops del bróker
   double minDist = (double)SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) * point;
   minDist += (tick.ask - tick.bid);
   if(slDist > 0 && slDist < minDist)
      slDist = minDist + point;
   if(tpDist > 0 && tpDist < minDist)
      tpDist = minDist + point;

   double sl = 0, tp = 0;
   if(slDist > 0)
      sl = RoundToTick(sym, isBuy ? price - slDist : price + slDist);
   if(tpDist > 0)
      tp = RoundToTick(sym, isBuy ? price + tpDist : price - tpDist);

   double lots = CalcLots(sym, slDist);

   //--- Margen suficiente
   double margin = 0;
   ENUM_ORDER_TYPE otype = isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(OrderCalcMargin(otype, sym, lots, price, margin) &&
      margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
     {
      LogEvent("ERROR", sym, isBuy ? "BUY" : "SELL", lots, price, sl, tp, 0,
               StringFormat("Margen insuficiente: necesita %.2f, libre %.2f", margin,
                            AccountInfoDouble(ACCOUNT_MARGIN_FREE)));
      return;
     }

   g_trade.SetTypeFillingBySymbol(sym);
   string cmt = "EMA_ADX";
   bool ok = isBuy ? g_trade.Buy(lots, sym, 0.0, sl, tp, cmt)
                   : g_trade.Sell(lots, sym, 0.0, sl, tp, cmt);

   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
      LogEvent("APERTURA", sym, isBuy ? "BUY" : "SELL", g_trade.ResultVolume(),
               g_trade.ResultPrice() > 0 ? g_trade.ResultPrice() : price, sl, tp, 0, why);
   else
      LogEvent("ERROR", sym, isBuy ? "BUY" : "SELL", lots, price, sl, tp, 0,
               StringFormat("Orden rechazada: %u %s", rc, g_trade.ResultRetcodeDescription()));
  }

//+------------------------------------------------------------------+
//| Evaluación de señales en la última vela cerrada                  |
//+------------------------------------------------------------------+
bool Evaluate(SymbolState &s)
  {
   double fast[], slow[], adx[], pdi[], mdi[], atr[];
   ArraySetAsSeries(fast, true);
   ArraySetAsSeries(slow, true);

   //--- índice 0 = última vela cerrada (shift 1), índice 1 = la anterior (shift 2)
   if(CopyBuffer(s.hFast, 0, 1, 2, fast) != 2) return false;
   if(CopyBuffer(s.hSlow, 0, 1, 2, slow) != 2) return false;
   if(CopyBuffer(s.hADX, 0, 1, 1, adx) != 1)  return false;   // ADX principal
   if(CopyBuffer(s.hADX, 1, 1, 1, pdi) != 1)  return false;   // +DI
   if(CopyBuffer(s.hADX, 2, 1, 1, mdi) != 1)  return false;   // -DI
   if(CopyBuffer(s.hATR, 0, 1, 1, atr) != 1)  return false;

   bool crossUp   = (fast[1] <= slow[1] && fast[0] > slow[0]);
   bool crossDown = (fast[1] >= slow[1] && fast[0] < slow[0]);
   if(!crossUp && !crossDown)
      return true;

   int dg = SymDigits(s.name);
   string info = StringFormat("EMA%d=%s EMA%d=%s ADX=%.2f +DI=%.2f -DI=%.2f ATR=%s",
                              InpFastEMA, D(fast[0], dg), InpSlowEMA, D(slow[0], dg),
                              adx[0], pdi[0], mdi[0], D(atr[0], dg));

   bool adxOk  = adx[0] > InpADXMin;
   bool buyOk  = crossUp   && adxOk && pdi[0] > mdi[0];
   bool sellOk = crossDown && adxOk && mdi[0] > pdi[0];
   string side = crossUp ? "BUY" : "SELL";

   //--- Filtro de tendencia: cierre de la última vela cerrada de la TF mayor frente a su EMA
   bool   trendOk  = true;
   string trendTxt = "";
   if(InpUseTrendFilter && (buyOk || sellOk))
     {
      double tEma[], tClose[];
      if(CopyBuffer(s.hTrend, 0, 1, 1, tEma) != 1 || CopyClose(s.name, InpTrendTF, 1, 1, tClose) != 1)
         return false;   // datos de la TF mayor aún no disponibles: reintentar
      trendOk  = buyOk ? (tClose[0] > tEma[0]) : (tClose[0] < tEma[0]);
      trendTxt = StringFormat(" | %s cierre=%s EMA%d=%s", EnumToString(InpTrendTF),
                              D(tClose[0], dg), InpTrendEMA, D(tEma[0], dg));
      info += trendTxt;
      if(!trendOk)
        {
         buyOk  = false;
         sellOk = false;
        }
     }

   if(!buyOk && !sellOk)
     {
      string reason = !adxOk ? StringFormat("ADX %.2f <= %.1f", adx[0], InpADXMin)
                    : !trendOk ? (crossUp ? "precio por debajo de la EMA de tendencia" : "precio por encima de la EMA de tendencia")
                    : (crossUp ? "+DI no está por encima de -DI" : "-DI no está por encima de +DI");
      LogEvent("SENAL_DESCARTADA", s.name, side, 0, 0, 0, 0, 0, "Cruce sin confirmación (" + reason + "). " + info);
      return true;
     }

   LogEvent("SENAL", s.name, side, 0, 0, 0, 0, 0, info);

   long  posType = -1;
   ulong ticket  = FindPosition(s.name, posType);
   if(ticket > 0)
     {
      bool sameDir = (buyOk && posType == POSITION_TYPE_BUY) || (sellOk && posType == POSITION_TYPE_SELL);
      if(sameDir)
        {
         LogEvent("INFO", s.name, side, 0, 0, 0, 0, 0, "Ya hay una posición abierta en la misma dirección");
         return true;
        }
      if(!InpCloseOnOpposite)
        {
         LogEvent("INFO", s.name, side, 0, 0, 0, 0, 0, "Posición contraria abierta; cierre por señal opuesta desactivado");
         return true;
        }
      g_trade.SetTypeFillingBySymbol(s.name);
      if(!g_trade.PositionClose(ticket))
        {
         LogEvent("ERROR", s.name, side, 0, 0, 0, 0, 0,
                  StringFormat("No se pudo cerrar la posición contraria #%I64u: %u %s", ticket,
                               g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription()));
         return true;
        }
     }

   if(!InTradingHours())
     {
      LogEvent("FILTRO_HORARIO", s.name, side, 0, 0, 0, 0, 0,
               StringFormat("Fuera del horario %02d-%02d h. No se abre la operación.", InpStartHour, InpEndHour));
      return true;
     }
   OpenTrade(s.name, buyOk, atr[0], info);
   return true;
  }

//--- Recorre todos los símbolos buscando velas nuevas
void Process()
  {
   if(CheckMaxLoss())
     {
      UpdateStatus();
      return;
     }

   for(int i = 0; i < ArraySize(g_syms); i++)
     {
      datetime t = iTime(g_syms[i].name, InpTimeframe, 0);
      if(t == 0 || t == g_syms[i].lastBar)
         continue;
      if(Evaluate(g_syms[i]))           // si faltan datos se reintenta en el siguiente ciclo
         g_syms[i].lastBar = t;
      if(g_halted)
         break;
     }
   UpdateStatus();
  }

//+------------------------------------------------------------------+
//| Eventos del EA                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpFastEMA <= 0 || InpSlowEMA <= 0 || InpFastEMA >= InpSlowEMA)
     {
      Print("Parámetros de EMA no válidos: la rápida debe ser menor que la lenta");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpTrendEMA <= 0)
     {
      Print("Periodo de la EMA de tendencia no válido");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpStartHour < 0 || InpStartHour > 23 || InpEndHour < 0 || InpEndHour > 23)
     {
      Print("Horas del filtro de horario no válidas (0-23)");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpADXPeriod <= 0 || InpATRPeriod <= 0 || InpSL < 0 || InpTP < 0 ||
      InpMaxLossPercent <= 0 || InpMaxLossPercent > 100)
     {
      Print("Parámetros no válidos (periodos, SL/TP o pérdida máxima)");
      return INIT_PARAMETERS_INCORRECT;
     }

   OpenLog();

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePoints);
   g_trade.SetAsyncMode(false);

   //--- Símbolos
   string parts[];
   int n = StringSplit(InpSymbols, ',', parts);
   ArrayResize(g_syms, 0);
   for(int i = 0; i < n; i++)
     {
      string sym = ResolveSymbol(parts[i]);
      if(sym == "")
        {
         LogEvent("AVISO", parts[i], "", 0, 0, 0, 0, 0, "Símbolo no encontrado en este bróker; se ignora");
         continue;
        }
      SymbolState s;
      s.name    = sym;
      s.hFast   = iMA(sym, InpTimeframe, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
      s.hSlow   = iMA(sym, InpTimeframe, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
      s.hADX    = iADX(sym, InpTimeframe, InpADXPeriod);
      s.hATR    = iATR(sym, InpTimeframe, InpATRPeriod);
      s.hTrend  = iMA(sym, InpTrendTF, InpTrendEMA, 0, MODE_EMA, PRICE_CLOSE);
      s.lastBar = iTime(sym, InpTimeframe, 0);   // solo cruces nuevos desde el arranque
      if(s.hFast == INVALID_HANDLE || s.hSlow == INVALID_HANDLE ||
         s.hADX == INVALID_HANDLE || s.hATR == INVALID_HANDLE || s.hTrend == INVALID_HANDLE)
        {
         LogEvent("ERROR", sym, "", 0, 0, 0, 0, 0, "No se pudieron crear los indicadores");
         continue;
        }
      int k = ArraySize(g_syms);
      ArrayResize(g_syms, k + 1);
      g_syms[k] = s;
     }
   if(ArraySize(g_syms) == 0)
     {
      Print("No hay símbolos válidos para operar");
      return INIT_FAILED;
     }

   //--- Saldo de referencia y bloqueo persistentes entre reinicios
   g_gvRef  = StringFormat("EMAADX_%I64u_REF", InpMagic);
   g_gvHalt = StringFormat("EMAADX_%I64u_HALT", InpMagic);
   if(InpResetReference || !GlobalVariableCheck(g_gvRef))
     {
      GlobalVariableSet(g_gvRef, AccountInfoDouble(ACCOUNT_BALANCE));
      GlobalVariableSet(g_gvHalt, 0.0);
     }
   g_refBalance = GlobalVariableGet(g_gvRef);
   g_halted     = GlobalVariableCheck(g_gvHalt) && GlobalVariableGet(g_gvHalt) > 0.5;

   string list = "";
   for(int i = 0; i < ArraySize(g_syms); i++)
      list += (i > 0 ? "," : "") + g_syms[i].name;
   LogEvent("INICIO", "", "", 0, 0, 0, 0, 0,
            StringFormat("Símbolos=%s TF=%s EMA %d/%d ADX %d>%.1f Tendencia=%s SL=%.2f TP=%.2f modo=%s Referencia=%.2f Límite=%.1f%%%s",
                         list, EnumToString(InpTimeframe), InpFastEMA, InpSlowEMA, InpADXPeriod, InpADXMin,
                         InpUseTrendFilter ? StringFormat("EMA%d %s", InpTrendEMA, EnumToString(InpTrendTF)) : "no",
                         InpSL, InpTP, EnumToString(InpSLTPMode), g_refBalance, InpMaxLossPercent,
                         g_halted ? " (BLOQUEADO por pérdida máxima)" : ""));

   EventSetTimer(1);   // para atender varios símbolos aunque el gráfico no reciba ticks
   UpdateStatus();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   for(int i = 0; i < ArraySize(g_syms); i++)
     {
      IndicatorRelease(g_syms[i].hFast);
      IndicatorRelease(g_syms[i].hSlow);
      IndicatorRelease(g_syms[i].hADX);
      IndicatorRelease(g_syms[i].hATR);
      IndicatorRelease(g_syms[i].hTrend);
     }
   LogEvent("FIN", "", "", 0, 0, 0, 0, 0, StringFormat("Robot detenido (motivo %d)", reason));
   if(g_log != INVALID_HANDLE)
     {
      FileClose(g_log);
      g_log = INVALID_HANDLE;
     }
   Comment("");
  }

void OnTick()  { Process(); }
void OnTimer() { Process(); }

//--- Registra en el historial los cierres (SL, TP, señal contraria, manual...)
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;
   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic)
      return;

   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT)
      return;

   string sym    = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   double vol    = HistoryDealGetDouble(trans.deal, DEAL_VOLUME);
   double price  = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) +
                   HistoryDealGetDouble(trans.deal, DEAL_SWAP) +
                   HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   long   dtype  = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   long   reason = HistoryDealGetInteger(trans.deal, DEAL_REASON);

   string why;
   switch((int)reason)
     {
      case DEAL_REASON_SL:     why = "Stop Loss";         break;
      case DEAL_REASON_TP:     why = "Take Profit";       break;
      case DEAL_REASON_SO:     why = "Stop Out del bróker"; break;
      case DEAL_REASON_EXPERT: why = "Cerrada por el robot"; break;
      default:                 why = "Cierre manual u otro"; break;
     }
   // el deal de cierre de una compra es una venta y viceversa
   string side = (dtype == DEAL_TYPE_SELL) ? "BUY" : "SELL";
   LogEvent("CIERRE", sym, side, vol, price, 0, 0, profit,
            StringFormat("%s | resultado %.2f %s", why, profit, AccountInfoString(ACCOUNT_CURRENCY)));
  }
//+------------------------------------------------------------------+
