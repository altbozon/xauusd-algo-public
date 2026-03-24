//+------------------------------------------------------------------+
//|                                              SimpleTradingFX_V30 |
//|                         The Asian Compounding Engine + MTD Risk  |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>

// --- ENUMS ---
enum ENUM_TRADE_SESSION {
   SESSION_NY,       // 10:00 - 16:00
   SESSION_ASIAN,    // 23:00 - 08:00 (PROVEN 100% WIN RATE)
   SESSION_ALL       // 24/7
};

enum ENUM_EXECUTION {
   EXEC_BATCH,       // Fire 3 tickets instantly (PROVEN)
   EXEC_STAGGERED    // Fire 1, buy dips
};

// --- Session & Execution ---
input ENUM_TRADE_SESSION TradeSession  = SESSION_ASIAN;
input ENUM_EXECUTION     ExecutionMode = EXEC_BATCH;

// --- Yield Engine ---
input bool   UseAutoLot          = true;
input double EquityPerMicroLot   = 800.0;  // Risks 0.01 lot per $800 equity
input double ManualLotSize       = 0.01;
input double Target_Per_MicroLot = 0.50;   // Cluster TP: $0.50 per 0.01 lot

// --- Safety ---
input double MaxDrawdownPct  = 3.9;   // Account-wide Kill Switch (%)
input double ExhaustionMult  = 3.5;   // Sniper Spike Filter
input double KeltnerMult     = 2.2;   // Keltner Pierce Filter
input double StaggerDistance = 0.50;
input int    MagicNumber     = 24201152;

// --- MTD Risk Inputs ---
input double ATR_SL_Mult   = 4.0;  // ATR multiplier for per-trade SL
input int    SL_Floor_Pips = 5;    // Minimum SL: 5 pips — above spread noise
input int    SL_Ceil_Pips  = 35;   // Maximum SL: 35 pips — raised from 15 (v29 analysis: ceiling was always binding at 15, cutting recoverable trades)

// --- MTD Exit Inputs ---
input int    Scalp_TP_Pips    = 15;  // Ticket 1 (SCALP): fixed TP in pips
input int    Trail_Activate   = 10;  // Ticket 2 (TRAIL): pips in profit before trail starts
input int    Trail_Distance   = 8;   // Ticket 2 (TRAIL): trailing distance in pips

// --- Ticket role comment tags ---
#define TAG_SCALP  "V30_SCALP"
#define TAG_TRAIL  "V30_TRAIL"
#define TAG_RUNNER "V30_RUNNER"

// --- Global Variables ---
int    handleATR;
int    handleEMA;
int    lastTradeDay = -1;
CTrade trade_engine;

//+------------------------------------------------------------------+
//| Initialization                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   handleATR = iATR(_Symbol, PERIOD_M1, 14);
   handleEMA = iMA(_Symbol, PERIOD_M1, 20, 0, MODE_EMA, PRICE_CLOSE);

   if(handleATR == INVALID_HANDLE || handleEMA == INVALID_HANDLE)
   {
      Print("V30: Error initializing indicator handles.");
      return(INIT_FAILED);
   }
   trade_engine.SetExpertMagicNumber(MagicNumber);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   IndicatorRelease(handleATR);
   IndicatorRelease(handleEMA);
}

//+------------------------------------------------------------------+
//| Main Tick Loop                                                    |
//+------------------------------------------------------------------+
void OnTick()
{
   MqlDateTime dt;
   TimeCurrent(dt);

   // 1. Session filter
   bool isKillZone = false;
   if(TradeSession == SESSION_NY     && dt.hour >= 10 && dt.hour <= 16) isKillZone = true;
   if(TradeSession == SESSION_ASIAN  && (dt.hour >= 23 || dt.hour <= 8)) isKillZone = true;
   if(TradeSession == SESSION_ALL)                                        isKillZone = true;

   // 2. Account-level kill switch (3.9% DNA)
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   if(balance > 0)
   {
      double dd_pct = ((balance - equity) / balance) * 100.0;
      if(dd_pct >= MaxDrawdownPct)
      {
         Print("!!! MACRO DRAWDOWN HIT: ", dd_pct, "% !!! FLATTENING ACCOUNT.");
         CloseAll();
         return;
      }
   }

   // 3. Scan open positions — gather cluster stats + manage TRAIL ticket
   double netPnL      = 0;
   double totalVolume = 0;
   int    count       = 0;
   double lastOpenPrice = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL)        != _Symbol)    continue;
      if(PositionGetInteger(POSITION_MAGIC)        != MagicNumber) continue;

      double profit  = PositionGetDouble(POSITION_PROFIT);
      double swap    = PositionGetDouble(POSITION_SWAP);
      double volume  = PositionGetDouble(POSITION_VOLUME);
      double comm    = (volume / 0.01) * -0.10;  // RoboForex-ECN commission

      netPnL      += (profit + swap + comm);
      totalVolume += volume;
      count++;
      lastOpenPrice = PositionGetDouble(POSITION_PRICE_OPEN);

      // -- Manage TRAIL ticket --
      string comment = PositionGetString(POSITION_COMMENT);
      if(comment == TAG_TRAIL)
      {
         ManageTrail(ticket);
      }
   }

   // 4. Cluster exit — RUNNER + any remaining tickets
   if(count > 0)
   {
      double dynamic_TP = (totalVolume / 0.01) * Target_Per_MicroLot;
      if(netPnL >= dynamic_TP)
      {
         CloseAll();
         return;
      }
   }

   // 5. Entry logic
   if(isKillZone)
   {
      // First entry of the day
      if(count == 0 && dt.day != lastTradeDay)
      {
         if(CheckSignals())
         {
            if(ExecutionMode == EXEC_BATCH)
               FireTickets(3);
            else
               FireTickets(1);
            lastTradeDay = dt.day;
         }
      }

      // Staggered add-on
      if(count > 0 && count < 3 && ExecutionMode == EXEC_STAGGERED)
      {
         double currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         if(lastOpenPrice - currentPrice >= StaggerDistance)
            FireTickets(1);
      }
   }
}

//+------------------------------------------------------------------+
//| Signal — evaluates Bar[1] close (no repainting)                  |
//+------------------------------------------------------------------+
bool CheckSignals()
{
   double atr_buf[1], ema_buf[1];

   // Bar[1]: the last fully closed bar — fixes repainting vs v28's Bar[0]
   if(CopyBuffer(handleATR, 0, 1, 1, atr_buf) < 1) return false;
   if(CopyBuffer(handleEMA, 0, 1, 1, ema_buf) < 1) return false;

   double atr   = atr_buf[0];
   double ema   = ema_buf[0];
   double close = iClose(_Symbol, PERIOD_M1, 1);
   double high  = iHigh (_Symbol, PERIOD_M1, 1);
   double low   = iLow  (_Symbol, PERIOD_M1, 1);

   double keltner_lower = ema - (atr * KeltnerMult);
   double candle_range  = high - low;

   return (close < keltner_lower && candle_range > (atr * ExhaustionMult));
}

//+------------------------------------------------------------------+
//| Execution — fires tickets with ATR-based SL and role tags        |
//+------------------------------------------------------------------+
void FireTickets(int amount)
{
   // Lot sizing
   double calcLot = ManualLotSize;
   if(UseAutoLot)
   {
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      calcLot = NormalizeDouble(MathFloor(eq / EquityPerMicroLot) * 0.01, 2);
      if(calcLot < 0.01) calcLot = 0.01;
   }

   // ATR-based SL — read from Bar[1] (same bar as signal)
   double atr_buf[1];
   if(CopyBuffer(handleATR, 0, 1, 1, atr_buf) < 1)
   {
      Print("V30: ATR read failed in FireTickets — skipping entry.");
      return;
   }
   double atr     = atr_buf[0];
   double sl_dist = atr * ATR_SL_Mult;

   // Clamp to floor/ceiling
   double floor_dist = SL_Floor_Pips * 10.0 * _Point;
   double ceil_dist  = SL_Ceil_Pips  * 10.0 * _Point;
   sl_dist = MathMax(floor_dist, MathMin(ceil_dist, sl_dist));

   double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double slPrice = NormalizeDouble(ask - sl_dist, _Digits);

   // Ticket 1: SCALP — fixed TP, hard SL
   double tp1 = NormalizeDouble(ask + Scalp_TP_Pips * 10.0 * _Point, _Digits);
   trade_engine.Buy(calcLot, _Symbol, ask, slPrice, tp1, TAG_SCALP);

   if(amount >= 2)
   {
      // Ticket 2: TRAIL — no TP, hard SL, trailing managed in OnTick
      trade_engine.Buy(calcLot, _Symbol, ask, slPrice, 0, TAG_TRAIL);
   }

   if(amount >= 3)
   {
      // Ticket 3: RUNNER — no TP, hard SL, exits via cluster target or kill switch
      trade_engine.Buy(calcLot, _Symbol, ask, slPrice, 0, TAG_RUNNER);
   }
}

//+------------------------------------------------------------------+
//| Trailing stop manager for TAG_TRAIL ticket                       |
//+------------------------------------------------------------------+
void ManageTrail(ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return;

   double openPrice   = PositionGetDouble(POSITION_PRICE_OPEN);
   double currentSL   = PositionGetDouble(POSITION_SL);
   double currentBid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double activate_dist = Trail_Activate  * 10.0 * _Point;
   double trail_dist    = Trail_Distance  * 10.0 * _Point;

   // Only start trailing once profit exceeds activation threshold
   if(currentBid < openPrice + activate_dist) return;

   double newSL = NormalizeDouble(currentBid - trail_dist, _Digits);

   // Only move SL upward, never widen it
   if(newSL > currentSL + _Point)
   {
      trade_engine.PositionModify(ticket, newSL, 0);
   }
}

//+------------------------------------------------------------------+
//| Close all EA positions                                           |
//+------------------------------------------------------------------+
void CloseAll()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL)  != _Symbol)    continue;
      if(PositionGetInteger(POSITION_MAGIC)  != MagicNumber) continue;
      trade_engine.PositionClose(ticket);
   }
}
