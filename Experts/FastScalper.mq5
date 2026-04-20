//+------------------------------------------------------------------+
//|                                                  FastScalper.mq5 |
//+------------------------------------------------------------------+
#property copyright "Viktor Tsvirinkal"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input parameters
input double   LotSize          = 0.10;   // Lot size
input int      MagicNumber      = 123456; // Magic number
input int      Slippage         = 10;     // Slippage (points)
input int      RangeLookback    = 40;     // Range lookback candles
input int      RangeLookback200 = 200;    // 200-candle range lookback
input double   RangeDistancePct = 0.50;   // Min distance as fraction of range
input int      PipTolerance     = 15;      // Tolerance in pips for hedge exits
input int      AtrPeriod        = 14;     // ATR period for profit target
input int InpMinSegTickCountThreshold = 100; // Minimum tick speed per 5 seconds for large candles

//--- Trading
CTrade trade;

enum TrendDirection
{
   TREND_NONE = 0,
   TREND_BULL = 1,
   TREND_BEAR = 2
};

//--- State
static datetime      LastM1BarTime = 0;
static TrendDirection CurrentTrend = TREND_NONE;
static double        PrevCandleLow = 0.0;
static double        PrevCandleHigh = 0.0;
static double        RangeCloseHigh = 0.0;
static double        RangeCloseLow  = 0.0;
static double        Range200CloseHigh = 0.0;
static double        Range200CloseLow  = 0.0;
static double        TrendPnLPips      = 0.0;
static double        HedgePnLPips      = 0.0;
static double        AtrValue          = 0.0;
static ulong         TrendTicket       = 0;
static ulong         HedgeTicket       = 0;
static double        TrendOpenPrice    = 0.0;
static double        HedgeOpenPrice    = 0.0;
static ENUM_POSITION_TYPE TrendType    = POSITION_TYPE_BUY;
static ENUM_POSITION_TYPE HedgeType    = POSITION_TYPE_SELL;
static bool          TrendTrackerSet   = false;
static bool          HedgeTrackerSet   = false;
static double        CycleHedgePnLPips = 0.0;
static datetime      TickCountBarTime  = 0;
static int           TickCount         = 0;
static int           SegTickCount[12];
static double        SegStartPrice[12];
static double        SegLastPrice[12];
static datetime      ReversalPendingBarTime = 0;
static int           ReversalPendingDir = 0; // 1=bull, -1=bear
static datetime      ReversalConfirmedBarTime = 0;
static int           ReversalConfirmedDir = 0; // 1=bull, -1=bear
static datetime      Seg0CheckedBarTime = 0;
static bool          HoldHedgeActive = false;
static double        HoldHedgeLevel = 0.0;
static ENUM_POSITION_TYPE HoldHedgeType = POSITION_TYPE_BUY;
static double        HoldHedgeLevelPending = 0.0;
static bool          HoldHedgePending = false;
static datetime      HoldHedgePendingBarTime = 0;
static ENUM_POSITION_TYPE HoldHedgeTypePending = POSITION_TYPE_BUY;
static bool          HedgePauseActive = false;
static datetime      HedgePauseBarTime = 0;
static int           HedgePauseDir = 0; // 1=bull, -1=bear
static double        HedgePausePrice = 0.0;
static double        HedgePausePrevDelta = 0.0;
static int           HedgePausePrevSeg = -1;
static int           HedgePauseMinSeg = -1;
static bool          CycleActive = false;
static datetime      FastSegBarTime = 0;

void EndCycle(const string reason)
{
   CycleActive = false;
   HoldHedgeActive = false;
   HoldHedgePending = false;
   HedgePauseActive = false;
   HedgePausePrevSeg = -1;
   HedgePauseMinSeg = -1;
   TrendPnLPips = 0.0;
   HedgePnLPips = 0.0;
   CycleHedgePnLPips = 0.0;
   TrendTicket = 0;
   HedgeTicket = 0;
   TrendOpenPrice = 0.0;
   HedgeOpenPrice = 0.0;
   TrendTrackerSet = false;
   HedgeTrackerSet = false;
   CurrentTrend = TREND_NONE;
   PrintFormat("##### Cycle ended | reason=%s", reason);
   if(FindPositionTicket(POSITION_TYPE_BUY) != 0)
      ClosePositionByType(POSITION_TYPE_BUY, "cycle end", "hedge");
   if(FindPositionTicket(POSITION_TYPE_SELL) != 0)
      ClosePositionByType(POSITION_TYPE_SELL, "cycle end", "hedge");
}

void PromoteHedgeToTrend(ENUM_POSITION_TYPE type)
{
   ulong ticket = FindPositionTicket(type);
   if(ticket == 0)
      return;
   if(!PositionSelectByTicket(ticket))
      return;
   TrendTicket = ticket;
   TrendType = type;
   TrendOpenPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   TrendPnLPips = 0.0;
   TrendTrackerSet = false;

   HedgeTicket = 0;
   HedgeOpenPrice = 0.0;
   HedgeTrackerSet = false;

   string side = (type == POSITION_TYPE_BUY) ? "BUY" : "SELL";
   PrintFormat("##### Promote hedge to trend | side=%s ticket=%I64u", side, ticket);
}

void ResetSegmentStats()
{
   for(int i = 0; i < 12; i++)
   {
      SegTickCount[i] = 0;
      SegStartPrice[i] = 0.0;
      SegLastPrice[i] = 0.0;
   }
}

void LogSegmentStats(datetime barTime)
{
   for(int i = 0; i < 12; i++)
   {
      double delta = 0.0;
      if(SegTickCount[i] > 0)
         delta = SegLastPrice[i] - SegStartPrice[i];
      PrintFormat("##### Tick segment | barTime=%s seg=%d ticks=%d delta=%.5f end=%.5f",
                  TimeToString(barTime, TIME_DATE|TIME_MINUTES),
                  i, SegTickCount[i], delta, SegLastPrice[i]);
   }
}

//+------------------------------------------------------------------+
//| Indicator initialization function                                |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(Slippage);
   trade.SetTypeFillingBySymbol(Symbol());
   Print("MarketDirection EA initialized");
   return(INIT_SUCCEEDED);
}
//+------------------------------------------------------------------+
//| Indicator deinitialization function                              |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Print("MarketDirection EA deinitialized. Reason: ", reason);
}
//+------------------------------------------------------------------+
//| Helper functions                                                 |
//+------------------------------------------------------------------+
double CandleBody(const MqlRates &r) { return(MathAbs(r.close - r.open)); }
double CandleRange(const MqlRates &r) { return(r.high - r.low); }
double UpperWick(const MqlRates &r) { return(r.high - MathMax(r.open, r.close)); }
double LowerWick(const MqlRates &r) { return(MathMin(r.open, r.close) - r.low); }
double PipSize()
{
   double point = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);
   if (_Symbol=="XAUUSD" ||_Symbol=="XAGUSD" )
      return(point * 10.0);
   if(digits == 3 || digits == 5)
      return(point * 10.0);
   return(point);
}

double GetPipsForType(ENUM_POSITION_TYPE type, double bid, double ask, double openPrice)
{
   double pip = PipSize();
   if(pip <= 0.0)
      return(0.0);
   if(type == POSITION_TYPE_BUY)
      return((bid - openPrice) / pip);
   return((openPrice - ask) / pip);
}

double GetPipsFromPrices(ENUM_POSITION_TYPE type, double openPrice, double closePrice)
{
   double pip = PipSize();
   if(pip <= 0.0)
      return(0.0);
   if(type == POSITION_TYPE_BUY)
      return((closePrice - openPrice) / pip);
   return((openPrice - closePrice) / pip);
}

void RegisterRolePosition(const string role, ENUM_POSITION_TYPE type)
{
   ulong ticket = FindPositionTicket(type);
   if(ticket == 0)
      return;
   if(!PositionSelectByTicket(ticket))
      return;
   double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   if(role == "trend")
   {
      TrendTicket = ticket;
      TrendType = type;
      TrendOpenPrice = openPrice;
      TrendPnLPips = 0.0;
      TrendTrackerSet = false;
      CycleHedgePnLPips = 0.0;
   }
   else if(role == "hedge")
   {
      HedgeTicket = ticket;
      HedgeType = type;
      HedgeOpenPrice = openPrice;
      HedgePnLPips = 0.0;
      HedgeTrackerSet = false;
   }
}

bool GetSinglePosition(string &role, ENUM_POSITION_TYPE &type, double &openPrice)
{
   int count = 0;
   ulong ticket = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(!PositionSelectByTicket(t))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != Symbol())
         continue;
      if((int)PositionGetInteger(POSITION_MAGIC) != MagicNumber)
         continue;
      count++;
      ticket = t;
      type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      if(count > 1)
         return(false);
   }
   if(count != 1)
      return(false);

   if(ticket == TrendTicket)
      role = "trend";
   else if(ticket == HedgeTicket)
      role = "hedge";
   else
      role = "unknown";

   return(true);
}

bool IsHammer(const MqlRates &r)
{
   double range = CandleRange(r);
   if(range <= 0.0) return(false);
   double body = CandleBody(r);
   return(body <= range * 0.30 && LowerWick(r) >= body * 2.0 && UpperWick(r) <= range * 0.25);
}

bool IsInvertedHammer(const MqlRates &r)
{
   double range = CandleRange(r);
   if(range <= 0.0) return(false);
   double body = CandleBody(r);
   return(body <= range * 0.30 && UpperWick(r) >= body * 2.0 && LowerWick(r) <= range * 0.25);
}

bool IsBullishEngulfing(const MqlRates &r1, const MqlRates &r2)
{
   return(r1.close > r1.open && r2.close < r2.open &&
          r1.open <= r2.close && r1.close >= r2.open);
}

bool IsBearishEngulfing(const MqlRates &r1, const MqlRates &r2)
{
   return(r1.close < r1.open && r2.close > r2.open &&
          r1.open >= r2.close && r1.close <= r2.open);
}

bool IsPiercingLine(const MqlRates &r1, const MqlRates &r2)
{
   double mid = (r2.open + r2.close) * 0.5;
   return(r2.close < r2.open && r1.close > r1.open &&
          r1.open < r2.low && r1.close > mid && r1.close < r2.open);
}

bool IsMorningStar(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   double r2range = CandleRange(r2);
   if(r2range <= 0.0) return(false);
   return(r3.close < r3.open &&
          CandleBody(r2) <= r2range * 0.40 &&
          r1.close > r1.open &&
          r1.close > (r3.open + r3.close) * 0.5);
}

bool IsEveningStar(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   double r2range = CandleRange(r2);
   if(r2range <= 0.0) return(false);
   return(r3.close > r3.open &&
          CandleBody(r2) <= r2range * 0.40 &&
          r1.close < r1.open &&
          r1.close < (r3.open + r3.close) * 0.5);
}

bool IsThreeWhiteSoldiers(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   return(r1.close > r1.open && r2.close > r2.open && r3.close > r3.open &&
          r1.close > r2.close && r2.close > r3.close);
}

bool Is3CandleReversalDown(const MqlRates &c1, const MqlRates &c2, const MqlRates &c3)
{
   double b1 = CandleBody(c1);
   double b2 = CandleBody(c2);
   double b3 = CandleBody(c3);
   bool shrinking = (b3 / 2.0 > b2) && (b2 / 2.0 > b1);
   bool bullish = (c3.close > c3.open && c2.close > c2.open && c1.close > c1.open);
   bool lowerCloses = (c2.close < c3.high && c1.close < c2.high);
   return(shrinking && bullish && lowerCloses);
}

bool Is3CandleReversalUp(const MqlRates &c1, const MqlRates &c2, const MqlRates &c3)
{
   double b1 = CandleBody(c1);
   double b2 = CandleBody(c2);
   double b3 = CandleBody(c3);
   bool shrinking = (b3 / 2.0 > b2) && (b2 / 2.0 > b1);
   bool bearish = (c3.close < c3.open && c2.close < c2.open && c1.close < c1.open);
   bool higherCloses = (c2.close > c3.low && c1.close > c2.low);
   return(shrinking && bearish && higherCloses);
}

bool IsTrendBearish(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   double body1 = CandleBody(r1);
   double body2 = CandleBody(r2);
   double body3 = CandleBody(r3);
   bool strict = (r1.high < r2.high && r2.high < r3.high &&
                  r1.low  < r2.low  && r2.low  < r3.low) && (body2>body3 || body1>body2);
   double smallWickLimit = body2 * 0.10;
   bool wickConfirm = (LowerWick(r2) <= smallWickLimit && body1 < body2/2 &&
                       r2.high < r3.high && r2.low < r3.low);
   return(strict || wickConfirm);
}

bool IsTrendBullish(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   double body1 = CandleBody(r1);
   double body2 = CandleBody(r2);
   double body3 = CandleBody(r3);
   bool strict = (r1.high > r2.high && r2.high > r3.high &&
                  r1.low  > r2.low  && r2.low  > r3.low) && (body2>body3 || body1>body2);
   double smallWickLimit = body2 * 0.10;
   bool wickConfirm = (UpperWick(r2) <= smallWickLimit && body1 < body2/2 &&
                       r2.high > r3.high && r2.low > r3.low);
   PrintFormat("##### BullTrend debug | r1[h=%.5f l=%.5f o=%.5f c=%.5f] r2[h=%.5f l=%.5f o=%.5f c=%.5f] r3[h=%.5f l=%.5f o=%.5f c=%.5f] body1=%.5f body2=%.5f body3=%.5f strict=%d wick=%d",
               r1.high, r1.low, r1.open, r1.close,
               r2.high, r2.low, r2.open, r2.close,
               r3.high, r3.low, r3.open, r3.close,
               body1, body2, body3, (strict?1:0), (wickConfirm?1:0));
   return(strict || wickConfirm);
}

bool IsBullishReversal(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   return(IsHammer(r1) || IsInvertedHammer(r1) || IsBullishEngulfing(r1, r2) ||
          IsPiercingLine(r1, r2) || IsMorningStar(r1, r2, r3) || IsThreeWhiteSoldiers(r1, r2, r3));
}

bool IsBearishReversal(const MqlRates &r1, const MqlRates &r2, const MqlRates &r3)
{
   bool shootingStar = IsInvertedHammer(r1);
   bool hangingMan = IsHammer(r1);
   return(shootingStar || hangingMan || IsBearishEngulfing(r1, r2) ||
          IsEveningStar(r1, r2, r3));
}

ulong FindPositionTicket(ENUM_POSITION_TYPE type)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(!PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != Symbol())
         continue;
      if((int)PositionGetInteger(POSITION_MAGIC) != MagicNumber)
         continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type)
         continue;
      return((ulong)PositionGetInteger(POSITION_TICKET));
   }
   return(0);
}

void ClosePositionByType(ENUM_POSITION_TYPE type, const string reason, const string role)
{
   ulong ticket = FindPositionTicket(type);
   if(ticket != 0)
   {
      if(!PositionSelectByTicket(ticket))
         return;
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double pnlPips = GetPipsForType(type, bid, ask, openPrice);
      string side = (type == POSITION_TYPE_BUY) ? "BUY" : "SELL";
      PrintFormat("##### Close trade | side=%s reason=%s ticket=%I64u", side, reason, ticket);
      if(trade.PositionClose(ticket))
      {
         if(role == "trend")
         {
            TrendPnLPips = pnlPips;
            TrendTicket = 0;
            TrendOpenPrice = 0.0;
            TrendTrackerSet = true;
            EndCycle("trend closed");
         }
         else if(role == "hedge")
         {
            HedgePnLPips = pnlPips;
            HedgeTicket = 0;
            HedgeOpenPrice = 0.0;
            HedgeTrackerSet = true;
            CycleHedgePnLPips += pnlPips;
         }
         PrintFormat("##### Profit tracker | role=%s pips=%.2f", role, (role == "trend" ? TrendPnLPips : HedgePnLPips));
      }
   }
}

bool SetStopLossForType(ENUM_POSITION_TYPE type, double slPrice, const string reason)
{
   ulong ticket = FindPositionTicket(type);
   if(ticket == 0)
      return(false);
   if(!PositionSelectByTicket(ticket))
      return(false);
   double tp = PositionGetDouble(POSITION_TP);
   string side = (type == POSITION_TYPE_BUY) ? "BUY" : "SELL";
   PrintFormat("##### Set SL | side=%s reason=%s sl=%.5f ticket=%I64u", side, reason, slPrice, ticket);
   return(trade.PositionModify(ticket, slPrice, tp));
}

bool IsNewM1Bar()
{
   datetime t = iTime(Symbol(), PERIOD_M1, 0);
   if(t == 0) return(false);
   if(t != LastM1BarTime)
   {
      LastM1BarTime = t;
      return(true);
   }
   return(false);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   bool breakoutBull, breakoutBear;
   datetime currentBarTime = iTime(Symbol(), PERIOD_M1, 0);
   if(currentBarTime != 0)
   {
      if(TickCountBarTime == 0)
      {
         TickCountBarTime = currentBarTime;
         TickCount = 0;
         ResetSegmentStats();
      }
      if(currentBarTime != TickCountBarTime)
      {
         PrintFormat("##### Tick count | barTime=%s ticks=%d",
                     TimeToString(TickCountBarTime, TIME_DATE|TIME_MINUTES), TickCount);
         LogSegmentStats(TickCountBarTime);
         TickCountBarTime = currentBarTime;
         TickCount = 0;
         ResetSegmentStats();
      }
      TickCount++;

      int seg = (int)((TimeCurrent() - currentBarTime) / 5);
      if(seg < 0) seg = 0;
      if(seg > 11) seg = 11;
      double price = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      if(SegTickCount[seg] == 0)
      {
         SegStartPrice[seg] = price;
         SegLastPrice[seg] = price;
      }
      else
      {
         SegLastPrice[seg] = price;
      }
      SegTickCount[seg]++;

      if(HedgePauseActive && HedgePauseBarTime != currentBarTime)
      {
         HedgePauseActive = false;
         HedgePausePrevSeg = -1;
      }

      double deltaSeg = 0.0;
      if(SegTickCount[seg] > 0)
         deltaSeg = SegLastPrice[seg] - SegStartPrice[seg];

      if(seg >= 1 && currentBarTime == TickCountBarTime && CycleActive)
      {
         int completedSeg = seg - 1;
         double deltaCompleted = 0.0;
         if(SegTickCount[completedSeg] > 0)
            deltaCompleted = SegLastPrice[completedSeg] - SegStartPrice[completedSeg];

         bool gateCycle = CycleActive;
         bool gatePause = !HedgePauseActive;
         bool gateTrend = (TrendTicket != 0);
         bool gateWindow = (seg <= 5);
         bool gateTicks = (SegTickCount[completedSeg] > InpMinSegTickCountThreshold);
         bool gateBullDelta = (deltaCompleted > 1.1);
         bool gateBearDelta = (deltaCompleted < -1.1);
         bool bullFast = (TrendType == POSITION_TYPE_BUY && gateTicks && gateBullDelta);
         bool bearFast = (TrendType == POSITION_TYPE_SELL && gateTicks && gateBearDelta);

         if(gateCycle && gatePause && gateTrend && gateWindow && (bullFast || bearFast))
         {
            ENUM_POSITION_TYPE hedgeType = (TrendType == POSITION_TYPE_BUY) ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;
            ulong hedgeTicket = FindPositionTicket(hedgeType);
            if(hedgeTicket != 0)
            {
               ClosePositionByType(hedgeType, "fast segment hedge close", "hedge");
               HedgePauseActive = true;
               HedgePauseBarTime = currentBarTime;
               HedgePauseDir = (TrendType == POSITION_TYPE_BUY) ? 1 : -1;
               HedgePausePrice = price;
               HedgePausePrevDelta = deltaCompleted;
               HedgePausePrevSeg = completedSeg;
               HedgePauseMinSeg = completedSeg + 1;
               FastSegBarTime = currentBarTime;
               PrintFormat("##### Hedge pause | barTime=%s dir=%s seg=%d ticks=%d delta=%.5f price=%.5f",
                           TimeToString(currentBarTime, TIME_DATE|TIME_MINUTES),
                           (HedgePauseDir > 0 ? "bull" : "bear"),
                           completedSeg, SegTickCount[completedSeg], deltaCompleted, price);
            }
         }
      }

      if(HedgePauseActive && HedgePauseBarTime == currentBarTime && CycleActive)
      {
         // Do not reopen hedge inside the same candle as fast segment
         double pipMove = 0.0;
         if(HedgePauseDir > 0)
            pipMove = (price - HedgePausePrice) / PipSize();
         else if(HedgePauseDir < 0)
            pipMove = (HedgePausePrice - price) / PipSize();

         double atrPips = (AtrValue > 0.0) ? (AtrValue * 0.8 / PipSize()) : 0.0;
         if(pipMove >= atrPips)
         {
            // defer reopen to next candle
         }
      }
      else if(HedgePauseActive && HedgePauseBarTime != currentBarTime && CycleActive)
      {
         double pipMove = 0.0;
         if(HedgePauseDir > 0)
            pipMove = (price - HedgePausePrice) / PipSize();
         else if(HedgePauseDir < 0)
            pipMove = (HedgePausePrice - price) / PipSize();

         double atrPips = (AtrValue > 0.0) ? (AtrValue * 0.8 / PipSize()) : 0.0;
         if(pipMove >= atrPips)
         {
            ENUM_POSITION_TYPE hedgeType = (HedgePauseDir > 0) ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;
            if(FindPositionTicket(hedgeType) == 0)
            {
               PrintFormat("##### Hedge reopen | reason=price move pips=%.2f", pipMove);
               if(hedgeType == POSITION_TYPE_SELL)
               {
                  if(trade.Sell(LotSize, Symbol()))
                     RegisterRolePosition("hedge", POSITION_TYPE_SELL);
               }
               else
               {
                  if(trade.Buy(LotSize, Symbol()))
                     RegisterRolePosition("hedge", POSITION_TYPE_BUY);
               }
            }
            HedgePauseActive = false;
         }
      }

      if(ReversalPendingBarTime == currentBarTime && Seg0CheckedBarTime != currentBarTime && seg >= 1)
      {
         double delta0 = 0.0;
         if(SegTickCount[0] > 0)
            delta0 = SegLastPrice[0] - SegStartPrice[0];
         bool confirm = false;
         if(ReversalPendingDir > 0)
            confirm = (SegTickCount[0] > InpMinSegTickCountThreshold && delta0 > 1.1);
         else if(ReversalPendingDir < 0)
            confirm = (SegTickCount[0] > InpMinSegTickCountThreshold && delta0 < -1.1);

         PrintFormat("##### Reversal confirm metrics | barTime=%s dir=%s seg0Ticks=%d seg0Delta=%.5f",
                     TimeToString(currentBarTime, TIME_DATE|TIME_MINUTES),
                     (ReversalPendingDir > 0 ? "bull" : "bear"),
                     SegTickCount[0], delta0);

         if(confirm)
         {
            ReversalConfirmedBarTime = currentBarTime;
            ReversalConfirmedDir = ReversalPendingDir;
            HoldHedgePending = true;
            HoldHedgePendingBarTime = currentBarTime;
            HoldHedgeTypePending = (ReversalPendingDir < 0) ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;
            PrintFormat("##### Reversal confirmation | barTime=%s result=confirmed dir=%s",
                        TimeToString(currentBarTime, TIME_DATE|TIME_MINUTES),
                        (ReversalPendingDir > 0 ? "bull" : "bear"));
         }
         else
         {
            PrintFormat("##### Reversal confirmation | barTime=%s result=not_confirmed dir=%s",
                        TimeToString(currentBarTime, TIME_DATE|TIME_MINUTES),
                        (ReversalPendingDir > 0 ? "bull" : "bear"));
         }
         ReversalPendingBarTime = 0;
         ReversalPendingDir = 0;
         Seg0CheckedBarTime = currentBarTime;
      }
   }
   if(IsNewM1Bar())
   {
      int needBars = MathMax(MathMax(RangeLookback, RangeLookback200) + 1, 6);
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      if(CopyRates(Symbol(), PERIOD_M1, 0, needBars, rates) < needBars)
         return;

      if(HoldHedgePending && rates[1].time >= HoldHedgePendingBarTime)
      {
         HoldHedgeActive = true;
         HoldHedgeLevel = (rates[1].open + rates[1].close) * 0.5;
         HoldHedgeType = HoldHedgeTypePending;
         HoldHedgePending = false;
         HoldHedgePendingBarTime = 0;
      }
      else if(HoldHedgeActive)
      {
         HoldHedgeLevel = (rates[1].open + rates[1].close) * 0.5;
      }

      if(FastSegBarTime == rates[1].time)
      {
         EndCycle("fast segment candle end");
      }

      PrevCandleLow = rates[1].low;
      PrevCandleHigh = rates[1].high;

      TrendDirection trend = TREND_NONE;
      if(IsTrendBearish(rates[1], rates[2], rates[3]))
         trend = TREND_BEAR;
      else if(IsTrendBullish(rates[1], rates[2], rates[3]))
         trend = TREND_BULL;

      double rangeHigh = rates[1].high;
      double rangeLow = rates[1].low;
      double closeHigh = rates[1].close;
      double closeLow = rates[1].close;
      for(int i = 2; i <= RangeLookback; i++)
      {
         if(rates[i].high > rangeHigh) rangeHigh = rates[i].high;
         if(rates[i].low < rangeLow) rangeLow = rates[i].low;
         if(rates[i].close > closeHigh) closeHigh = rates[i].close;
         if(rates[i].close < closeLow) closeLow = rates[i].close;
      }
      double rangeSize = rangeHigh - rangeLow;
      if(rangeSize <= 0.0)
         return;
      RangeCloseHigh = closeHigh;
      RangeCloseLow = closeLow;

      double closeHigh200 = rates[1].close;
      double closeLow200 = rates[1].close;
      for(int i = 2; i <= RangeLookback200; i++)
      {
         if(rates[i].close > closeHigh200) closeHigh200 = rates[i].close;
         if(rates[i].close < closeLow200) closeLow200 = rates[i].close;
      }
      Range200CloseHigh = closeHigh200;
      Range200CloseLow = closeLow200;

      int atrHandle = iATR(Symbol(), PERIOD_M1, AtrPeriod);
      if(atrHandle != INVALID_HANDLE)
      {
         double atrBuf[];
         ArraySetAsSeries(atrBuf, true);
         if(CopyBuffer(atrHandle, 0, 0, 1, atrBuf) > 0)
            AtrValue = atrBuf[0];
         IndicatorRelease(atrHandle);
      }

      double openPrice = rates[0].open;
      bool distanceOk = false;
      if(trend == TREND_BEAR)
         distanceOk = (openPrice - rangeLow) > (rangeSize * RangeDistancePct);
      else if(trend == TREND_BULL)
         distanceOk = (rangeHigh - openPrice) > (rangeSize * RangeDistancePct);

      bool reversalDown = (CurrentTrend == TREND_BULL) &&
                          (Is3CandleReversalDown(rates[1], rates[2], rates[3]) || IsBearishReversal(rates[1], rates[2], rates[3]));
      bool reversalUp = (CurrentTrend == TREND_BEAR) &&
                        (Is3CandleReversalUp(rates[1], rates[2], rates[3]) || IsBullishReversal(rates[1], rates[2], rates[3]));

      if(reversalUp)
      {
         breakoutBull = false;
         breakoutBear = false;
         ClosePositionByType(POSITION_TYPE_SELL, "3-candle reversal up", "trend");
         PrintFormat("##### Trend ended (3-candle reversal up) | trend=BEAR time=%s",
                     TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES));
         ReversalPendingBarTime = rates[0].time;
         ReversalPendingDir = 1;
         Seg0CheckedBarTime = 0;
         HoldHedgeLevelPending = (rates[1].open + rates[1].close) * 0.5;
         PrintFormat("##### Reversal confirmation | barTime=%s result=pending dir=bull",
                     TimeToString(rates[0].time, TIME_DATE|TIME_MINUTES));
      }
      if(reversalDown)
      {
         breakoutBull = false;
         breakoutBear = false;
         ClosePositionByType(POSITION_TYPE_BUY, "3-candle reversal down", "trend");
         PrintFormat("##### Trend ended (3-candle reversal down) | trend=BULL time=%s",
                     TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES));
         ReversalPendingBarTime = rates[0].time;
         ReversalPendingDir = -1;
         Seg0CheckedBarTime = 0;
         HoldHedgeLevelPending = (rates[1].open + rates[1].close) * 0.5;
         PrintFormat("##### Reversal confirmation | barTime=%s result=pending dir=bear",
                     TimeToString(rates[0].time, TIME_DATE|TIME_MINUTES));
      }

      if(!reversalUp && !reversalDown)
      {
         breakoutBull = (Range200CloseHigh > 0.0 && openPrice >= Range200CloseHigh);
         breakoutBear = (Range200CloseLow > 0.0 && openPrice <= Range200CloseLow);
         if(breakoutBull || breakoutBear)
         {
            trend = breakoutBull ? TREND_BULL : TREND_BEAR;
            distanceOk = true;
         }
      }

      double runningTrendPips = 0.0;
      if(TrendTicket != 0 && PositionSelectByTicket(TrendTicket))
      {
         double bidNow = SymbolInfoDouble(Symbol(), SYMBOL_BID);
         double askNow = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
         double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         ENUM_POSITION_TYPE ttype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         runningTrendPips = GetPipsForType(ttype, bidNow, askNow, openPrice);
      }
      PrintFormat("# time=%s, trend=%s, breakout=%s, reversalUp=%d, reversalDown=%d, trendPips=%.2f, hedgeTotalPips=%.2f",
                  TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES),
                  (trend==0 ? "none":trend==1 ? "bullish":"bearish"),
                  (breakoutBull ? "bullish":(breakoutBear ? "bearish":"none")),
                  reversalUp, reversalDown, runningTrendPips, CycleHedgePnLPips);

      CurrentTrend = trend;
      if(trend == TREND_BEAR)
         PrintFormat("##### 3-candle setup detected | trend=BEAR time=%s distanceOk=%s",
                     TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES),
                     (distanceOk ? "true" : "false"));
      else if(trend == TREND_BULL)
         PrintFormat("##### 3-candle setup detected | trend=BULL time=%s distanceOk=%s",
                     TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES),
                     (distanceOk ? "true" : "false"));

      if(trend == TREND_BEAR)
      {
         if(FindPositionTicket(POSITION_TYPE_SELL) == 0)
            PrintFormat("##### Open trend trade | side=SELL trend=BEAR reason=3-candle trend");
         if(FindPositionTicket(POSITION_TYPE_SELL) == 0)
         {
            if(trade.Sell(LotSize, Symbol()))
            {
               RegisterRolePosition("trend", POSITION_TYPE_SELL);
                  CycleActive = true;
            }
         }
      }
      else if(trend == TREND_BULL)
      {
         if(FindPositionTicket(POSITION_TYPE_BUY) == 0)
            PrintFormat("##### Open trend trade | side=BUY trend=BULL reason=3-candle trend");
         if(FindPositionTicket(POSITION_TYPE_BUY) == 0)
         {
            if(trade.Buy(LotSize, Symbol()))
            {
               RegisterRolePosition("trend", POSITION_TYPE_BUY);
                  CycleActive = true;
            }
         }
      }

      if(HoldHedgeActive)
      {
         bool matchesTrend = (trend == TREND_BEAR && HoldHedgeType == POSITION_TYPE_SELL) ||
                             (trend == TREND_BULL && HoldHedgeType == POSITION_TYPE_BUY);
         if(matchesTrend)
         {
            PrintFormat("##### Hedge promotion trigger | barTime=%s side=%s",
                        TimeToString(rates[1].time, TIME_DATE|TIME_MINUTES),
                        (HoldHedgeType == POSITION_TYPE_BUY ? "BUY" : "SELL"));
            PromoteHedgeToTrend(HoldHedgeType);
         }
      }

      datetime prevOpen = rates[1].time;
      datetime currOpen = rates[0].time;
      if(trend == TREND_BEAR)
      {
         ulong hedgeTicket = FindPositionTicket(POSITION_TYPE_BUY);
         if(hedgeTicket != 0 && PositionSelectByTicket(hedgeTicket))
         {
            datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
            if(openTime >= prevOpen && openTime < currOpen)
            {
               double profit = PositionGetDouble(POSITION_PROFIT);
               if(profit > 0.0)
                  ClosePositionByType(POSITION_TYPE_BUY, "hedge first candle closed in profit", "hedge");
            }
         }
      }
      else if(trend == TREND_BULL)
      {
         ulong hedgeTicket = FindPositionTicket(POSITION_TYPE_SELL);
         if(hedgeTicket != 0 && PositionSelectByTicket(hedgeTicket))
         {
            datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
            if(openTime >= prevOpen && openTime < currOpen)
            {
               double profit = PositionGetDouble(POSITION_PROFIT);
               if(profit > 0.0)
                  ClosePositionByType(POSITION_TYPE_SELL, "hedge first candle closed in profit", "hedge");
            }
         }
      }

      if(ReversalConfirmedBarTime == rates[1].time)
      {
         HoldHedgeActive = true;
         HoldHedgeLevel = (rates[1].open + rates[1].close) * 0.5;
         HoldHedgeType = (ReversalConfirmedDir < 0) ? POSITION_TYPE_SELL : POSITION_TYPE_BUY;
         ReversalConfirmedBarTime = 0;
         ReversalConfirmedDir = 0;
      }
   }

   if(CurrentTrend == TREND_BEAR)
   {
      ulong buyTicket = FindPositionTicket(POSITION_TYPE_BUY);
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double tol = PipTolerance * PipSize();
      double prevBodyLow = MathMin(iOpen(Symbol(), PERIOD_M1, 1), iClose(Symbol(), PERIOD_M1, 1));
      double prevLow = PrevCandleLow;
      double lowerWick = prevBodyLow - prevLow;
      double bearHedgeTrigger = prevBodyLow - (lowerWick * 0.8);
      if(lowerWick > 0.0 && buyTicket == 0 && CycleActive && !HedgePauseActive && bid > 0.0 && bid <= bearHedgeTrigger)
      {
         PrintFormat("##### Open hedge trade | side=BUY trend=BEAR reason=80%% lower wick trigger price=%.5f trigger=%.5f",
                     bid, bearHedgeTrigger);
         if(trade.Buy(LotSize, Symbol()))
            RegisterRolePosition("hedge", POSITION_TYPE_BUY);
      }
      if(buyTicket != 0 && TrendTrackerSet && bid > 0.0 && bid <= (PrevCandleLow - tol))
      {
         PrintFormat("##### Close trade | side=BUY reason=hedge stop (below prev low) price=%.5f prevLow=%.5f tol=%.5f",
                     bid, PrevCandleLow, tol);
         ClosePositionByType(POSITION_TYPE_BUY, "hedge stop (below prev low)", "hedge");
      }

      ulong sellTicket = FindPositionTicket(POSITION_TYPE_SELL);
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      if(sellTicket != 0 && bid > 0.0 && RangeCloseLow > 0.0 && bid <= RangeCloseLow)
      {
         bool breakout200 = (Range200CloseLow > 0.0 && bid <= Range200CloseLow);
         if(!breakout200)
         {
            PrintFormat("##### Close trade | side=SELL reason=range close hit (40) price=%.5f rangeCloseLow=%.5f",
                        bid, RangeCloseLow);
            ClosePositionByType(POSITION_TYPE_SELL, "range close hit (40)", "trend");
            PrintFormat("##### Trend ended (range close hit) | trend=BEAR price=%.5f rangeCloseLow=%.5f",
                        bid, RangeCloseLow);
         }
      }
   }
   else if(CurrentTrend == TREND_BULL)
   {
      ulong sellTicket = FindPositionTicket(POSITION_TYPE_SELL);
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      double tol = PipTolerance * PipSize();
      double prevBodyHigh = MathMax(iOpen(Symbol(), PERIOD_M1, 1), iClose(Symbol(), PERIOD_M1, 1));
      double prevHigh = PrevCandleHigh;
      double upperWick = prevHigh - prevBodyHigh;
      double bullHedgeTrigger = prevBodyHigh + (upperWick * 0.8);
      if(upperWick > 0.0 && sellTicket == 0 && CycleActive && !HedgePauseActive && ask > 0.0 && ask >= bullHedgeTrigger)
      {
         PrintFormat("##### Open hedge trade | side=SELL trend=BULL reason=80%% upper wick trigger price=%.5f trigger=%.5f",
                     ask, bullHedgeTrigger);
         if(trade.Sell(LotSize, Symbol()))
            RegisterRolePosition("hedge", POSITION_TYPE_SELL);
      }
      if(sellTicket != 0 && TrendTrackerSet && ask > 0.0 && ask >= (PrevCandleHigh + tol))
      {
         PrintFormat("##### Close trade | side=SELL reason=hedge stop (above prev high) price=%.5f prevHigh=%.5f tol=%.5f",
                     ask, PrevCandleHigh, tol);
         ClosePositionByType(POSITION_TYPE_SELL, "hedge stop (above prev high)", "hedge");
      }

      ulong buyTicket = FindPositionTicket(POSITION_TYPE_BUY);
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      if(buyTicket != 0 && ask > 0.0 && RangeCloseHigh > 0.0 && ask >= RangeCloseHigh)
      {
         bool breakout200 = (Range200CloseHigh > 0.0 && ask >= Range200CloseHigh);
         if(!breakout200)
         {
            PrintFormat("##### Close trade | side=BUY reason=range close hit (40) price=%.5f rangeCloseHigh=%.5f",
                        ask, RangeCloseHigh);
            ClosePositionByType(POSITION_TYPE_BUY, "range close hit (40)", "trend");
            PrintFormat("##### Trend ended (range close hit) | trend=BULL price=%.5f rangeCloseHigh=%.5f",
                        ask, RangeCloseHigh);
         }
      }
   }

   if(HoldHedgeActive)
   {
      if(HoldHedgeType == POSITION_TYPE_SELL)
      {
         ulong hedgeTicket = FindPositionTicket(POSITION_TYPE_SELL);
         double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
         if(hedgeTicket != 0 && bid > 0.0 && bid >= HoldHedgeLevel)
         {
            ClosePositionByType(POSITION_TYPE_SELL, "hedge hold level revisit", "hedge");
            HoldHedgeActive = false;
         }
      }
      else
      {
         ulong hedgeTicket = FindPositionTicket(POSITION_TYPE_BUY);
         double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
         if(hedgeTicket != 0 && ask > 0.0 && ask <= HoldHedgeLevel)
         {
            ClosePositionByType(POSITION_TYPE_BUY, "hedge hold level revisit", "hedge");
            HoldHedgeActive = false;
         }
      }
   }

   if(TrendTicket != 0 && PositionSelectByTicket(TrendTicket))
   {
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      double trendOpen = PositionGetDouble(POSITION_PRICE_OPEN);
      ENUM_POSITION_TYPE trendType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double runningTrendPips = GetPipsForType(trendType, bid, ask, trendOpen);
      double runningHedgePips = 0.0;
      if(HedgeTicket != 0 && PositionSelectByTicket(HedgeTicket))
      {
         double hedgeOpen = PositionGetDouble(POSITION_PRICE_OPEN);
         ENUM_POSITION_TYPE hedgeType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         runningHedgePips = GetPipsForType(hedgeType, bid, ask, hedgeOpen);
      }
      PrintFormat("##### Trend close check | trendPips=%.2f hedgeSumPips=%.2f",
                  runningTrendPips, (CycleHedgePnLPips + runningHedgePips));
      double atrPips = (AtrValue > 0.0) ? (AtrValue * 0.8 / PipSize()) : 0.0;
      double combinedPips = runningTrendPips + CycleHedgePnLPips + runningHedgePips;
      bool fastSegThisBar = (FastSegBarTime != 0 && currentBarTime == FastSegBarTime);
      if(!fastSegThisBar && combinedPips > atrPips)
      {
         EndCycle("combined P/L target");
         ClosePositionByType(POSITION_TYPE_BUY, "combined P/L target", "hedge");
         ClosePositionByType(POSITION_TYPE_SELL, "combined P/L target", "hedge");
         ClosePositionByType(trendType, "combined P/L target", "trend");
      }
   }

   string role;
   ENUM_POSITION_TYPE type = POSITION_TYPE_BUY;
   double openPrice = 0.0;
   if(GetSinglePosition(role, type, openPrice) && role != "unknown")
   {
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      double runningPips = GetPipsForType(type, bid, ask, openPrice);
      if(role == "hedge" && TrendTrackerSet)
      {
         bool inConfirmWindow = (ReversalPendingBarTime != 0 &&
                                 currentBarTime == ReversalPendingBarTime &&
                                 (TimeCurrent() - currentBarTime) < 5);
         bool pendingHold = (HoldHedgePending && currentBarTime == HoldHedgePendingBarTime);
         double atrPips = (AtrValue > 0.0) ? (AtrValue * 0.8 / PipSize()) : 0.0;
         if(!HoldHedgeActive && !pendingHold && !inConfirmWindow && (TrendPnLPips + runningPips) > atrPips)
            ClosePositionByType(type, "remaining trade profit target", "hedge");
      }
   }
}

//+------------------------------------------------------------------+
//| Trade transaction handler                                        |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD)
      return;
   ulong deal = trans.deal;
   if(deal == 0)
      return;
   if((string)HistoryDealGetString(deal, DEAL_SYMBOL) != Symbol())
      return;
   if((int)HistoryDealGetInteger(deal, DEAL_MAGIC) != MagicNumber)
      return;
   if((int)HistoryDealGetInteger(deal, DEAL_ENTRY) != DEAL_ENTRY_OUT)
      return;

   ulong positionId = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
   double closePrice = HistoryDealGetDouble(deal, DEAL_PRICE);
   int reason = (int)HistoryDealGetInteger(deal, DEAL_REASON);

   if(positionId == TrendTicket && TrendOpenPrice > 0.0)
   {
      double pnl = GetPipsFromPrices(TrendType, TrendOpenPrice, closePrice);
      TrendPnLPips = pnl;
      TrendTicket = 0;
      TrendOpenPrice = 0.0;
      TrendTrackerSet = true;
      PrintFormat("##### Profit tracker | role=trend pips=%.2f reason=deal_reason_%d", TrendPnLPips, reason);
      EndCycle("trend closed (deal)");
   }
   else if(positionId == HedgeTicket && HedgeOpenPrice > 0.0)
   {
      double pnl = GetPipsFromPrices(HedgeType, HedgeOpenPrice, closePrice);
      HedgePnLPips = pnl;
      HedgeTicket = 0;
      HedgeOpenPrice = 0.0;
      HedgeTrackerSet = true;
      CycleHedgePnLPips += pnl;
      PrintFormat("##### Profit tracker | role=hedge pips=%.2f reason=deal_reason_%d", HedgePnLPips, reason);
   }
}
//+------------------------------------------------------------------+
