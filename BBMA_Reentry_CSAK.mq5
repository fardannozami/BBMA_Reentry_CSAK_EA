//+------------------------------------------------------------------+
//|                                           BBMA_Reentry_CSAK.mq5 |
//|  EA: Reentry M15, Konfirmasi CSAK M5                             |
//+------------------------------------------------------------------+
#property description "Reentry M15 + konfirmasi CSAK M5 (BBMA Oma Ally OmniView)"
#property version "1.00"
#property tester_indicator "BBMA_Oma_Ally_OmniView\\BBMA_Oma_Ally_OmniView.ex5"

#include <Trade/Trade.mqh>

//--- input parameters
input group "Trade"
input double InpLots = 0.01;          // Lot size
input double InpSLPips = 100;         // Stop Loss (pips)
input double InpTPPips = 200;         // Take Profit (pips)
input double InpPipSize = 0.10;       // Pip size (gold: 0.10)
input int InpMaxSpreadPoints = 0;     // Max spread (points, 0 = off)
input ulong InpMagic = 20261201;      // Magic number

input group "Signal"
input int InpReentryValidBars = 4;    // Reentry M15 berlaku N bar M15
input string InpIndicatorName = "BBMA_Oma_Ally_OmniView\\BBMA_Oma_Ally_OmniView"; // Indicator path

//--- buffer index dari BBMA_Oma_Ally_OmniView (SetIndexBuffer)
#define BUF_CSAK_SELL 14
#define BUF_CSAK_BUY 15
#define BUF_RET_SELL 20
#define BUF_RET_BUY 21

CTrade trade;

int handleM15 = INVALID_HANDLE;
int handleM5 = INVALID_HANDLE;

datetime lastBarM15 = 0;
datetime lastBarM5 = 0;

//--- state reentry: 1 = buy, -1 = sell, 0 = tidak ada
int armedDir = 0;
datetime armedFrom = 0;
datetime armedUntil = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   handleM15 = iCustom(_Symbol, PERIOD_M15, InpIndicatorName);
   handleM5 = iCustom(_Symbol, PERIOD_M5, InpIndicatorName);

   if (handleM15 == INVALID_HANDLE || handleM5 == INVALID_HANDLE)
   {
      Print("Indicator tidak ditemukan: ", InpIndicatorName);
      return (INIT_FAILED);
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);

   return (INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   IndicatorRelease(handleM15);
   IndicatorRelease(handleM5);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- 1. Reentry M15 pada bar yang sudah close
   datetime t15 = iTime(_Symbol, PERIOD_M15, 0);
   if (t15 != 0 && t15 != lastBarM15)
   {
      int dir;
      if (ReadSignal(handleM15, PERIOD_M15, BUF_RET_SELL, BUF_RET_BUY, dir))
      {
         lastBarM15 = t15;
         if (dir != 0)
         {
            armedDir = dir;
            armedFrom = t15;
            armedUntil = t15 + InpReentryValidBars * PeriodSeconds(PERIOD_M15);
         }
      }
   }

   //--- 2. Konfirmasi CSAK M5 pada bar yang sudah close
   datetime t5 = iTime(_Symbol, PERIOD_M5, 0);
   if (t5 == 0 || t5 == lastBarM5)
      return;

   int csakDir;
   if (!ReadSignal(handleM5, PERIOD_M5, BUF_CSAK_SELL, BUF_CSAK_BUY, csakDir))
      return;
   lastBarM5 = t5;

   if (armedDir == 0)
      return;

   if (t5 > armedUntil)
   {
      armedDir = 0;
      return;
   }

   // CSAK M5 harus terjadi setelah candle reentry M15 close
   if (t5 - PeriodSeconds(PERIOD_M5) < armedFrom)
      return;

   if (csakDir != armedDir)
      return;

   if (HasOpenPosition())
      return;

   if (InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints)
      return;

   if (OpenPosition(armedDir))
      armedDir = 0;
}

//+------------------------------------------------------------------+
//| Baca sinyal sell/buy pada bar close terakhir (shift 1)           |
//| dir: 1 = buy, -1 = sell, 0 = tidak ada                           |
//+------------------------------------------------------------------+
bool ReadSignal(int handle, ENUM_TIMEFRAMES tf, int sellBuf, int buyBuf, int &dir)
{
   dir = 0;

   // CopyBuffer dulu: di Strategy Tester indikator baru dihitung saat datanya diminta
   double sell[1], buy[1];
   if (CopyBuffer(handle, sellBuf, 1, 1, sell) != 1)
      return (false);
   if (CopyBuffer(handle, buyBuf, 1, 1, buy) != 1)
      return (false);

   if (BarsCalculated(handle) < Bars(_Symbol, tf))
      return (false);

   bool isSell = (sell[0] != EMPTY_VALUE && sell[0] != 0);
   bool isBuy = (buy[0] != EMPTY_VALUE && buy[0] != 0);

   if (isSell && !isBuy)
      dir = -1;
   if (isBuy && !isSell)
      dir = 1;

   return (true);
}

//+------------------------------------------------------------------+
//| Cek posisi terbuka milik EA ini                                  |
//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for (int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if (PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == (long)InpMagic)
         return (true);
   }
   return (false);
}

//+------------------------------------------------------------------+
//| Open posisi dengan SL/TP dalam pips                              |
//+------------------------------------------------------------------+
bool OpenPosition(int dir)
{
   double slDist = InpSLPips * InpPipSize;
   double tpDist = InpTPPips * InpPipSize;
   string comment = "Reentry M15 + CSAK M5";

   bool ok;
   if (dir == 1)
   {
      double price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double sl = NormalizeDouble(price - slDist, _Digits);
      double tp = NormalizeDouble(price + tpDist, _Digits);
      ok = trade.Buy(InpLots, _Symbol, price, sl, tp, comment);
   }
   else
   {
      double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double sl = NormalizeDouble(price + slDist, _Digits);
      double tp = NormalizeDouble(price - tpDist, _Digits);
      ok = trade.Sell(InpLots, _Symbol, price, sl, tp, comment);
   }

   if (!ok)
      Print("Open posisi gagal: ", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());

   return (ok);
}
//+------------------------------------------------------------------+
