//+------------------------------------------------------------------+
//|                                           BBMA_Reentry_CSAK.mq5 |
//|  EA: Reentry (default M15), Konfirmasi CSAK (default M5)         |
//+------------------------------------------------------------------+
#property description "Reentry + konfirmasi CSAK timeframe lebih kecil (BBMA Oma Ally OmniView)"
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
input ENUM_TIMEFRAMES InpSignalTF = PERIOD_M15; // Timeframe Reentry
input ENUM_TIMEFRAMES InpConfirmTF = PERIOD_M5; // Timeframe konfirmasi CSAK
input int InpReentryValidBars = 4;    // Reentry berlaku N bar timeframe Reentry
input string InpIndicatorName = "BBMA_Oma_Ally_OmniView\\BBMA_Oma_Ally_OmniView"; // Indicator path

//--- buffer index dari BBMA_Oma_Ally_OmniView (SetIndexBuffer)
#define BUF_CSAK_SELL 14
#define BUF_CSAK_BUY 15
#define BUF_RET_SELL 20
#define BUF_RET_BUY 21

CTrade trade;

int handleSignal = INVALID_HANDLE;
int handleConfirm = INVALID_HANDLE;

datetime lastBarSignal = 0;
datetime lastBarConfirm = 0;

//--- state reentry: 1 = buy, -1 = sell, 0 = tidak ada
int armedDir = 0;
datetime armedFrom = 0;
datetime armedUntil = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   handleSignal = iCustom(_Symbol, InpSignalTF, InpIndicatorName);
   handleConfirm = iCustom(_Symbol, InpConfirmTF, InpIndicatorName);

   if (handleSignal == INVALID_HANDLE || handleConfirm == INVALID_HANDLE)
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
   IndicatorRelease(handleSignal);
   IndicatorRelease(handleConfirm);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- 1. Reentry pada bar timeframe Reentry yang sudah close
   datetime tSignal = iTime(_Symbol, InpSignalTF, 0);
   if (tSignal != 0 && tSignal != lastBarSignal)
   {
      int dir;
      if (ReadSignal(handleSignal, InpSignalTF, BUF_RET_SELL, BUF_RET_BUY, dir))
      {
         lastBarSignal = tSignal;
         if (dir != 0)
         {
            armedDir = dir;
            armedFrom = tSignal;
            armedUntil = tSignal + InpReentryValidBars * PeriodSeconds(InpSignalTF);
         }
      }
   }

   //--- 2. Konfirmasi CSAK pada bar timeframe konfirmasi yang sudah close
   datetime tConfirm = iTime(_Symbol, InpConfirmTF, 0);
   if (tConfirm == 0 || tConfirm == lastBarConfirm)
      return;

   int csakDir;
   if (!ReadSignal(handleConfirm, InpConfirmTF, BUF_CSAK_SELL, BUF_CSAK_BUY, csakDir))
      return;
   lastBarConfirm = tConfirm;

   if (armedDir == 0)
      return;

   if (tConfirm > armedUntil)
   {
      armedDir = 0;
      return;
   }

   // CSAK harus terjadi setelah candle Reentry close
   if (tConfirm - PeriodSeconds(InpConfirmTF) < armedFrom)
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
   string comment = "Reentry " + StringSubstr(EnumToString(InpSignalTF), 7) +
                    " + CSAK " + StringSubstr(EnumToString(InpConfirmTF), 7);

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
