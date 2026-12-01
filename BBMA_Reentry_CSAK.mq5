//+------------------------------------------------------------------+
//|                                           BBMA_Reentry_CSAK.mq5 |
//|  EA: CSM H1 (valid jika CSAK H4) → Reentry H1 → CSAK M15         |
//+------------------------------------------------------------------+
#property description "CSM (valid jika CSAK di timeframe besar) → Reentry searah → konfirmasi CSAK timeframe kecil (BBMA Oma Ally OmniView)"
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
input ENUM_TIMEFRAMES InpHigherTF = PERIOD_H4;   // Timeframe validasi CSM (CSAK)
input ENUM_TIMEFRAMES InpSignalTF = PERIOD_H1;   // Timeframe CSM & Reentry
input ENUM_TIMEFRAMES InpConfirmTF = PERIOD_M15; // Timeframe konfirmasi CSAK
input int InpTrendLookback = 200;     // Bangun state dari N bar ke belakang
input string InpIndicatorName = "BBMA_Oma_Ally_OmniView\\BBMA_Oma_Ally_OmniView"; // Indicator path

//--- buffer index dari BBMA_Oma_Ally_OmniView (SetIndexBuffer)
#define BUF_CSAK_SELL 14
#define BUF_CSAK_BUY 15
#define BUF_CSM_SELL 18 // CS Momentum Sell (close <= Lower BB)
#define BUF_CSM_BUY 19  // CS Momentum Buy (close >= Upper BB)
#define BUF_RET_SELL 20
#define BUF_RET_BUY 21

CTrade trade;

int handleHigher = INVALID_HANDLE;
int handleSignal = INVALID_HANDLE;
int handleConfirm = INVALID_HANDLE;

datetime lastBarSignal = 0;
datetime lastBarConfirm = 0;

//--- arah: 1 = buy, -1 = sell, 0 = tidak ada
//--- CSM yang menunggu candle timeframe besar close
int pendingDir = 0;
datetime pendingHigherOpen = 0;

//--- setup aktif dari CSM valid; batal oleh CSAK berlawanan di timeframe CSM
int trendDir = 0;
datetime trendFrom = 0;
bool trendReady = false;

//--- Reentry yang menunggu konfirmasi CSAK
int armedDir = 0;
datetime armedFrom = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   handleHigher = iCustom(_Symbol, InpHigherTF, InpIndicatorName);
   handleSignal = iCustom(_Symbol, InpSignalTF, InpIndicatorName);
   handleConfirm = iCustom(_Symbol, InpConfirmTF, InpIndicatorName);

   if (handleHigher == INVALID_HANDLE || handleSignal == INVALID_HANDLE || handleConfirm == INVALID_HANDLE)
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
   IndicatorRelease(handleHigher);
   IndicatorRelease(handleSignal);
   IndicatorRelease(handleConfirm);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   //--- 1. CSM, validasi dan Reentry pada bar timeframe CSM yang sudah close
   datetime tSignal = iTime(_Symbol, InpSignalTF, 0);
   if (tSignal != 0 && tSignal != lastBarSignal)
   {
      if (!trendReady && ReplayHistory())
         trendReady = true;

      if (trendReady && ProcessSignalBar(1, true))
         lastBarSignal = tSignal;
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
//| Bangun state CSM dari histori (tanpa membuka Reentry)            |
//+------------------------------------------------------------------+
bool ReplayHistory()
{
   pendingDir = 0;
   trendDir = 0;
   armedDir = 0;

   int from = MathMin(InpTrendLookback, Bars(_Symbol, InpSignalTF) - 1);
   for (int s = from; s >= 2; s--)
   {
      if (!ProcessSignalBar(s, false))
         return (false);
   }
   return (true);
}

//+------------------------------------------------------------------+
//| Proses satu bar timeframe CSM yang sudah close                   |
//| allowArm = false saat replay histori                             |
//+------------------------------------------------------------------+
bool ProcessSignalBar(int shift, bool allowArm)
{
   datetime barOpen = iTime(_Symbol, InpSignalTF, shift);
   if (barOpen == 0)
      return (false);
   datetime barClose = barOpen + PeriodSeconds(InpSignalTF);

   int csak, csm, ret;
   if (!ReadSignal(handleSignal, InpSignalTF, BUF_CSAK_SELL, BUF_CSAK_BUY, csak, shift))
      return (false);
   if (!ReadSignal(handleSignal, InpSignalTF, BUF_CSM_SELL, BUF_CSM_BUY, csm, shift))
      return (false);
   if (!ReadSignal(handleSignal, InpSignalTF, BUF_RET_SELL, BUF_RET_BUY, ret, shift))
      return (false);

   //--- hitung state baru dulu, simpan setelah semua data terbaca
   int newTrend = trendDir;
   int newArmed = armedDir;
   int newPending = pendingDir;
   datetime newPendingOpen = pendingHigherOpen;

   // CSAK berlawanan setelah CSM membatalkan setup, Reentry dan CSM pending
   if (csak != 0)
   {
      if (csak == -newTrend)
      {
         newTrend = 0;
         newArmed = 0;
      }
      if (csak == -newPending)
         newPending = 0;
   }

   // CSM baru menunggu candle timeframe besar tempat CSM terjadi
   if (csm != 0)
   {
      int hShift = iBarShift(_Symbol, InpHigherTF, barOpen);
      if (hShift < 0)
         return (false);
      newPending = csm;
      newPendingOpen = iTime(_Symbol, InpHigherTF, hShift);
   }

   // Candle timeframe besar sudah close: CSM valid jika candle itu CSAK searah
   bool validated = false;
   if (newPending != 0 && barClose >= newPendingOpen + PeriodSeconds(InpHigherTF))
   {
      int hShift = iBarShift(_Symbol, InpHigherTF, newPendingOpen, true);
      int higherCsak;
      if (hShift < 1 || !ReadSignal(handleHigher, InpHigherTF, BUF_CSAK_SELL, BUF_CSAK_BUY, higherCsak, hShift))
         return (false);

      if (higherCsak == newPending)
      {
         if (newPending != newTrend)
            newArmed = 0;
         newTrend = newPending;
         validated = true;
      }
      newPending = 0;
   }

   trendDir = newTrend;
   armedDir = newArmed;
   pendingDir = newPending;
   pendingHigherOpen = newPendingOpen;
   if (validated)
      trendFrom = barClose;

   // Reentry searah setelah CSM valid
   if (allowArm && ret != 0 && ret == trendDir && barOpen >= trendFrom)
   {
      armedDir = ret;
      armedFrom = barClose;
   }

   return (true);
}

//+------------------------------------------------------------------+
//| Baca sinyal sell/buy pada bar close (default shift 1)            |
//| dir: 1 = buy, -1 = sell, 0 = tidak ada                           |
//+------------------------------------------------------------------+
bool ReadSignal(int handle, ENUM_TIMEFRAMES tf, int sellBuf, int buyBuf, int &dir, int shift = 1)
{
   dir = 0;

   // CopyBuffer dulu: di Strategy Tester indikator baru dihitung saat datanya diminta
   double sell[1], buy[1];
   if (CopyBuffer(handle, sellBuf, shift, 1, sell) != 1)
      return (false);
   if (CopyBuffer(handle, buyBuf, shift, 1, buy) != 1)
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
