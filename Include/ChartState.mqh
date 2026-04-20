//+------------------------------------------------------------------+
//|                                                   ChartState.mqh |
//+------------------------------------------------------------------+
#property copyright "Viktor Tsvirinkal"
#property strict

#define DONCHIAN_SIDE_CLOSES_MIN 4

//+------------------------------------------------------------------+
//| ChartState: holds state for one timeframe.                       |
//| state: 1=bullish, 0=range, -1=bearish (T3 ribbon).               |
//| Donchian levels = last completed candle. prevTop/prevBottom      |
//| computed inside Update().                                        |
//+------------------------------------------------------------------+
class ChartState {
private:
   bool m_initialzed;
   ENUM_TIMEFRAMES     m_tf;
   int                 m_donchianLen;
   int                 m_state;       // 1 bullish, 0 range, -1 bearish
   double              m_donchHigh;
   double              m_donchLow;
   double              m_prevTop;
   double              m_prevBottom;
   double              m_prevTop2;     // second previous top (older swing)
   double              m_prevBottom2;  // second previous bottom (older swing)
   int                 m_prevTopIndex;      // bar shift of the most-recent top pivot
   int                 m_prevBottomIndex;   // bar shift of the most-recent bottom pivot
   int                 m_prevTop2Index;     // bar shift of the second top pivot
   int                 m_prevBottom2Index;  // bar shift of the second bottom pivot
   int                 m_breakout;    // 1 bullish, 0 none, -1 bearish
   int                 m_t3_3;        // T3(3) trend: 1 bullish, 0 range, -1 bearish
   int                 m_t3_10;       // T3(10) trend: 1 bullish, 0 range, -1 bearish
   int                 m_t3_20;       // T3(20) trend: 1 bullish, 0 range, -1 bearish
   int                 m_t3_50;       // T3(50) trend: 1 bullish, 0 range, -1 bearish
   int                 m_t3_200;      // T3(200) trend: 1 bullish, 0 range, -1 bearish
   int                 m_t3CachedBars;
   double              m_t3_values_3[];
   double              m_t3_values_8[];
   double              m_t3_values_10[];
   double              m_t3_values_20[];
   double              m_t3_values_50[];
   double              m_t3_values_100[];
   double              m_t3_values_200[];

   void CalculateT3(int period, double &buffer[], double vFactor = 0.7)
   {
      int bars = Bars(_Symbol, m_tf);
      ArrayResize(buffer, bars);
      ArraySetAsSeries(buffer, true);
      ArrayInitialize(buffer, 0.0);
      if(period < 1 || bars <= 0) {
         return;
      }

      double closePrices[];
      ArrayResize(closePrices, bars);
      ArraySetAsSeries(closePrices, true);
      if(CopyClose(_Symbol, m_tf, 0, bars, closePrices) != bars) {
         return;
      }

      // added for debugging
      datetime times[];
      ArrayResize(times, bars);
      ArraySetAsSeries(times, true);
      if(CopyTime(_Symbol, m_tf, 0, bars, times) != bars) {
         return;
      }

      double c1 = -vFactor * vFactor * vFactor;
      double c2 = 3.0 * vFactor * vFactor + 3.0 * vFactor * vFactor * vFactor;
      double c3 = -6.0 * vFactor * vFactor - 3.0 * vFactor - 3.0 * vFactor * vFactor * vFactor;
      double c4 = 1.0 + 3.0 * vFactor + vFactor * vFactor * vFactor + 3.0 * vFactor * vFactor;
      double alpha = 2.0 / (1.0 + period);

      double work[][6];
      ArrayResize(work, bars);

      for(int index = bars - 1; index >= 0; index--) {
         double closePrice = closePrices[index];
         for(int k = 0; k < 6; k++) {
            work[index][k] = (index < bars - 1) ? work[index + 1][k] : closePrice;
         }

         if(index < bars - 1 && period > 1) {
            work[index][0] = work[index + 1][0] + alpha * (closePrice        - work[index + 1][0]);
            work[index][1] = work[index + 1][1] + alpha * (work[index][0]    - work[index + 1][1]);
            work[index][2] = work[index + 1][2] + alpha * (work[index][1]    - work[index + 1][2]);
            work[index][3] = work[index + 1][3] + alpha * (work[index][2]    - work[index + 1][3]);
            work[index][4] = work[index + 1][4] + alpha * (work[index][3]    - work[index + 1][4]);
            work[index][5] = work[index + 1][5] + alpha * (work[index][4]    - work[index + 1][5]);
         }
         buffer[index] = c1 * work[index][5] + c2 * work[index][4] + c3 * work[index][3] + c4 * work[index][2];
      }
   }

   void RefreshT3Cache()
   {
      m_t3CachedBars = Bars(_Symbol, m_tf);
      CalculateT3(3, m_t3_values_3);
      CalculateT3(8, m_t3_values_8);
      CalculateT3(10, m_t3_values_10);
      CalculateT3(20, m_t3_values_20);
      CalculateT3(50, m_t3_values_50);
      CalculateT3(100, m_t3_values_100);
      CalculateT3(200, m_t3_values_200);
   }

   double GetCachedT3Value(int period, int shift) const
   {
      if(shift < 0 || shift >= m_t3CachedBars) {
         return(0.0);
      }
      switch(period) {
         case 3:   return(m_t3_values_3[shift]);
         case 8:   return(m_t3_values_8[shift]);
         case 10:  return(m_t3_values_10[shift]);
         case 20:  return(m_t3_values_20[shift]);
         case 50:  return(m_t3_values_50[shift]);
         case 100: return(m_t3_values_100[shift]);
         case 200: return(m_t3_values_200[shift]);
      }
      return(0.0);
   }

   int ComputeT3TrendFromValues(double t1, double t2)
   {
      if(t1 == 0.0 || t2 == 0.0) {
         return(0);
      }
      if(t1 > t2) {
         return(1);
      }
      if(t1 < t2) {
         return(-1);
      }
      return(0);
   }

   int ComputeT3TrendAtShift(int period, int shift)
   {
      double t1 = GetCachedT3Value(period, shift);
      double t2 = GetCachedT3Value(period, shift + 1);
      return(ComputeT3TrendFromValues(t1, t2));
   }

   int ComputeT3RibbonTrendAtShift(int shift)
   {
      const int p1 = 10, p2 = 20, p3 = 50, p4 = 100;
      double t1 = GetCachedT3Value(p1, shift);
      double t2 = GetCachedT3Value(p2, shift);
      double t3 = GetCachedT3Value(p3, shift);
      double t4 = GetCachedT3Value(p4, shift);
      double t1prev = GetCachedT3Value(p1, shift + 1);
      double t2prev = GetCachedT3Value(p2, shift + 1);
      double t3prev = GetCachedT3Value(p3, shift + 1);
      double t4prev = GetCachedT3Value(p4, shift + 1);
      if(t1 == 0.0 || t2 == 0.0 || t3 == 0.0 || t4 == 0.0 ||
         t1prev == 0.0 || t2prev == 0.0 || t3prev == 0.0) {
         return(0);
      }
      double s1 = t1 - t1prev;
      double s2 = t2 - t2prev;
      double s3 = t3 - t3prev;
      double s4 = t4 - t4prev;
      if(t1 > t2 && t2 > t3 && s1 > 0.0 && s2 > 0.0 && s3 > 0.0 && s4 > 0) {
         return(1);
      }
      if(t1 < t2 && t2 < t3 && s1 < 0.0 && s2 < 0.0 && s3 < 0.0 && s4 < 0) {
         return(-1);
      }
      return(0);
   }

   int ComputeT3RibbonTrend()
   {
      return(ComputeT3RibbonTrendAtShift(1));
   }

   void ComputeDonchianLevels(ENUM_TIMEFRAMES tf)
   {
      const int lastClosedBar = 1;
      int len = (m_donchianLen > 0 ? m_donchianLen : 10);
      m_donchHigh = iHigh(_Symbol, tf, lastClosedBar);
      m_donchLow  = iLow(_Symbol, tf, lastClosedBar);
      for(int i = 1; i < len; i++) {
         int bar = lastClosedBar + i;
         double h = iHigh(_Symbol, tf, bar);
         double l = iLow(_Symbol, tf, bar);
         if(h > m_donchHigh) {
            m_donchHigh = h;
         }
         if(l < m_donchLow) {
            m_donchLow  = l;
         }
      }
   }

   void GetDonchianLevelsAtBar(ENUM_TIMEFRAMES tf, int startBar, double &highOut, double &lowOut)
   {
      highOut = iHigh(_Symbol, tf, startBar);
      lowOut  = iLow(_Symbol, tf, startBar);
      int len = (m_donchianLen > 0 ? m_donchianLen : 10);
      for(int i = 1; i < len; i++) {
         int bar = startBar + i;
         double h = iHigh(_Symbol, tf, bar);
         double l = iLow(_Symbol, tf, bar);
         if(h > highOut) {
            highOut = h;
         }
         if(l < lowOut) {
            lowOut  = l;
         }
      }
   }

   bool BarHitsLowerChannel(int barIndex, int maxBarIndex)
   {
      double donchH, donchL;
      GetDonchianLevelsAtBar(m_tf, barIndex, donchH, donchL);
      double cLow = iLow(_Symbol, m_tf, barIndex);
      if(cLow <= donchL) {
         return(true);
      }
      if(barIndex + DONCHIAN_SIDE_CLOSES_MIN - 1 > maxBarIndex) {
         return(false);
      }
      for(int k = 0; k < DONCHIAN_SIDE_CLOSES_MIN; k++) {
         int j = barIndex + k;
         GetDonchianLevelsAtBar(m_tf, j, donchH, donchL);
         double mid = (donchH + donchL) * 0.5;
         if(iClose(_Symbol, m_tf, j) >= mid) {
            return(false);
         }
      }
      return(true);
   }

   bool BarHitsUpperChannel(int barIndex, int maxBarIndex)
   {
      double donchH, donchL;
      GetDonchianLevelsAtBar(m_tf, barIndex, donchH, donchL);
      double cHigh = iHigh(_Symbol, m_tf, barIndex);
      if(cHigh >= donchH) {
         return(true);
      }
      if(barIndex + DONCHIAN_SIDE_CLOSES_MIN - 1 > maxBarIndex) {
         return(false);
      }
      for(int k = 0; k < DONCHIAN_SIDE_CLOSES_MIN; k++) {
         int j = barIndex + k;
         GetDonchianLevelsAtBar(m_tf, j, donchH, donchL);
         double mid = (donchH + donchL) * 0.5;
         if(iClose(_Symbol, m_tf, j) <= mid) {
            return(false);
         }
      }
      return(true);
   }

   int ComputeBreakout()
   {
      const int startShift = 30;
      const int lookback   = 90;
      const int lastShift  = 1;
      int bars = Bars(_Symbol, m_tf);
      if(bars <= startShift + lookback) {
         return(0);
      }
      double lastClose = iClose(_Symbol, m_tf, lastShift);
      bool higherThanAll = true;
      bool lowerThanAll  = true;
      for(int shift = startShift; shift < startShift + lookback; shift++) {
         double c = iClose(_Symbol, m_tf, shift);
         if(lastClose <= c) {
            higherThanAll = false;
         }
         if(lastClose >= c) {
            lowerThanAll  = false;
         }
         if(!higherThanAll && !lowerThanAll) {
            break;
         }
      }
      if(higherThanAll) {
         return(1);
      }
      if(lowerThanAll) {
         return(-1);
      }
      return(0);
   }

   int ComputeT3_200TrendAtShift(int shift)
   {
      return(ComputeT3TrendAtShift(200, shift));
   }

   int ComputeT3_200Trend()
   {
      return(ComputeT3_200TrendAtShift(1));
   }

public:
   ChartState() : m_tf(PERIOD_CURRENT), m_donchianLen(10), m_state(0), m_donchHigh(0.0), m_donchLow(0.0), m_prevTop(0.0), m_prevBottom(0.0), m_prevTop2(0.0), m_prevBottom2(0.0), m_prevTopIndex(-1), m_prevBottomIndex(-1), m_prevTop2Index(-1), m_prevBottom2Index(-1), m_breakout(0), m_t3_3(0), m_t3_10(0), m_t3_20(0), m_t3_50(0), m_t3_200(0), m_t3CachedBars(0) {}

   ChartState(ENUM_TIMEFRAMES tf, int donchianLen)
      : m_tf(tf), m_donchianLen(donchianLen), m_state(0), m_donchHigh(0.0), m_donchLow(0.0), m_prevTop(0.0), m_prevBottom(0.0), m_prevTop2(0.0), m_prevBottom2(0.0), m_prevTopIndex(-1), m_prevBottomIndex(-1), m_prevTop2Index(-1), m_prevBottom2Index(-1), m_breakout(0), m_t3_3(0), m_t3_10(0), m_t3_20(0), m_t3_50(0), m_t3_200(0), m_t3CachedBars(0) {}

   // Call when a new closed candle is available (e.g. on new bar). Uses m_tf and m_donchianLen from constructor.
   void Update()
   {
      RefreshT3Cache();
      m_t3_3 = ComputeT3TrendAtShift(3, 1);
      m_t3_10 = ComputeT3TrendAtShift(10, 1);
      m_t3_20 = ComputeT3TrendAtShift(20, 1);
      m_t3_50 = ComputeT3TrendAtShift(50, 1);
      m_t3_200 = ComputeT3_200Trend();
      m_state = ComputeT3RibbonTrend();

      ComputeDonchianLevels(m_tf);
      ComputePrevTopAndBottom();
      m_breakout = ComputeBreakout();
      m_initialzed = true;
   }

   bool IsInitialized() {
      return m_initialzed;
   }
   
   // Reuse Update() so T3 values are calculated only in one place.
   void UpdateTrendOnly()
   {
      Update();
   }

   // Read cached trend values at an arbitrary shift without recalculating T3.
   void UpdateTrendOnlyAtShift(int shift)
   {
      m_t3_3 = ComputeT3TrendAtShift(3, shift);
      m_t3_10 = ComputeT3TrendAtShift(10, shift);
      m_t3_20 = ComputeT3TrendAtShift(20, shift);
      m_t3_50 = ComputeT3TrendAtShift(50, shift);
      m_t3_200 = ComputeT3_200TrendAtShift(shift);
      m_state = ComputeT3RibbonTrendAtShift(shift);
   }

   int    GetState()        const { return(m_state); }
   ENUM_TIMEFRAMES GetTF()  const { return(m_tf); }
   int    GetT3_3()         const { return(m_t3_3); }
   int    GetT3_10()        const { return(m_t3_10); }
   int    GetT3_20()        const { return(m_t3_20); }
   int    GetT3_50()        const { return(m_t3_50); }
   int    GetT3_200()       const { return(m_t3_200); }
   double GetT3Value(int period, int shift) const { return(GetCachedT3Value(period, shift)); }
   int    GetBreakout()     const { return(m_breakout); }
   double GetDonchianHigh() const { return(m_donchHigh); }
   double GetDonchianLow()  const { return(m_donchLow); }
   double GetPrevTop()          const { return(m_prevTop); }
   double GetPrevBottom()       const { return(m_prevBottom); }
   double GetPrevTop2()         const { return(m_prevTop2); }
   double GetPrevBottom2()      const { return(m_prevBottom2); }
   int    GetPrevTopIndex()      const { return(m_prevTopIndex); }
   int    GetPrevBottomIndex()   const { return(m_prevBottomIndex); }
   int    GetPrevTop2Index()     const { return(m_prevTop2Index); }
   int    GetPrevBottom2Index()  const { return(m_prevBottom2Index); }
   int    GetStateAtShift(int shift) { return(ComputeT3RibbonTrendAtShift(shift)); }
   int    GetT3_200AtShift(int shift) { return(ComputeT3_200TrendAtShift(shift)); }
   int    GetT3TrendAtShift(int period, int shift) { return ComputeT3TrendAtShift(period, shift); }
   
   // Returns the number of closed candles (bars) the T3(50) direction has been
   // continuously held.  Counts from bar 1 backwards until a bar whose T3(50)
   // direction is strictly opposite to the current direction is found.
   // Returns 0 when the current direction is flat (0).
   int GetT3_50Age()
   {
      if(m_t3_50 == 0) return(0);
      int age = 1;
      for(int shift = 2; shift < m_t3CachedBars; shift++) {
         int dir = ComputeT3TrendAtShift(50, shift);
         if(dir == -m_t3_50) break;   // found the opposite direction — stop
         if(dir == m_t3_50)  age++;   // same direction — keep counting
      }
      return(age);
   }
   void   GetDonchianLevelsAtShift(int shift, double &highOut, double &lowOut)
   {
      GetDonchianLevelsAtBar(m_tf, shift, highOut, lowOut);
   }
   double GetDonchianHighAtShift(int shift)
   {
      double highOut, lowOut;
      GetDonchianLevelsAtBar(m_tf, shift, highOut, lowOut);
      return(highOut);
   }
   double GetDonchianLowAtShift(int shift)
   {
      double highOut, lowOut;
      GetDonchianLevelsAtBar(m_tf, shift, highOut, lowOut);
      return(lowOut);
   }

   // True when ranging (m_state==0) and previous top is approximately at same level as second previous top (tolerance 10% of range).
   bool IsPreviousTopRevisited() const
   {
      if(m_state != 0) {
         return(false);
      }
      double range = m_prevTop - m_prevBottom;
      if(range <= 0.0 || m_prevTop2 == 0.0) {
         return(false);
      }
      double tolerance = 0.1 * range;
      return(MathAbs(m_prevTop - m_prevTop2) <= tolerance);
   }

   // True when ranging (m_state==0) and previous bottom is approximately at same level as second previous bottom (tolerance 10% of range).
   bool IsPreviousBottomRevisited() const
   {
      if(m_state != 0) {
         return(false);
      }
      double range = MathAbs(m_prevTop - m_prevBottom);
      if(range <= 0.0 || m_prevBottom2 == 0.0) {
         return(false);
      }
      double tolerance = 0.1 * range;
      return(MathAbs(m_prevBottom - m_prevBottom2) <= tolerance);
   }

   // True if current bid is at previous top level (within tolerancePercent of range).
   bool IsAtPreviousTop(double tolerancePercent = 10) const
   {
      // if the m_prevTop2 on the same level as m_prevTop then use m_prevTop as the target level.
      // if the m_prevTop2 is much lower than the m_prevTop and m_prevBottom and m_prevBottom2 are on the same level, then use prevTop2 as the target level.
      double targetLevel = m_prevTop;
      if (!ArePrevTopsOnSameLevel() && ArePrevBottomsOnSameLevel()) {
         double prevRange = m_prevTop - m_prevBottom; 
         double prevRange2 = m_prevTop2 - m_prevBottom2; 
         if (prevRange2 > prevRange*3) {
            targetLevel = m_prevTop2;
         }
      }
      
      double range = MathAbs(m_prevBottom - targetLevel);
      if(range <= 0.0) {
         return(false);
      }
      double tolerance = (tolerancePercent / 100.0) * range;
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      return(MathAbs(bid - targetLevel) <= tolerance);
   }
   
   // True if current ask is at previous bottom level (within tolerancePercent of range).
   bool IsAtPreviousBottom(double tolerancePercent = 10) const
   {
      // if the prevBottom2 on the same level as prevBottom then use prevBottom as the target level.
      // if the prevBottom2 is much lower than the prevBottom and prevTop and prevTop2 are on the same level, then use prevBottom2 as the target level.
      double targetLevel = m_prevBottom;
      if (!ArePrevBottomsOnSameLevel() && ArePrevTopsOnSameLevel()) {
         double prevRange = m_prevTop - m_prevBottom; 
         double prevRange2 = m_prevTop2 - m_prevBottom2; 
         if (prevRange2 > prevRange*3) {
            targetLevel = m_prevBottom2;
         }
      }
      
      double range = m_prevTop - targetLevel;
      if(range <= 0.0) {
         return(false);
      }
      double tolerance = (tolerancePercent / 100.0) * range;
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      return(MathAbs(ask - targetLevel) <= tolerance);
   }
   
   // True if prevTop is at prevTop2 level (within tolerancePercent of range).
   bool ArePrevTopsOnSameLevel(double tolerancePercent = 10) const
   {
      if (m_prevTop==0 || m_prevTop2==0||m_prevBottom==0 || m_prevBottom2==0) return false;

      double range = (m_prevTop+m_prevTop2)/2 - (m_prevBottom + m_prevBottom2)/2;
      if(range <= 0.0) {
         return(false);
      }
      double tolerance = (tolerancePercent / 100.0) * range;
     // double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      return(MathAbs(m_prevTop - m_prevTop2) <= tolerance);
   }
   
   // True if prevTop is at prevTop2 level (within tolerancePercent of range).
   bool ArePrevBottomsOnSameLevel(double tolerancePercent = 10) const
   {
      if (m_prevTop==0 || m_prevTop2==0||m_prevBottom==0 || m_prevBottom2==0) return false;

      double range = (m_prevTop+m_prevTop2)/2 - (m_prevBottom + m_prevBottom2)/2;
      if(range <= 0.0) {
         return(false);
      }
      double tolerance = (tolerancePercent / 100.0) * range;
      //double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      return(MathAbs(m_prevBottom - m_prevBottom2) <= tolerance);
   }
     
   bool ComputePrevTopAndBottom(int startBar = 1)
   {
      // Guard: when called for the current bar (startBar > 1) and a valid pivot set
      // already exists, skip the full recomputation if candles 1 and 2 are both on
      // the same side of their respective Donchian midlines — no midline cross means
      // no new pivot can have formed since the last call.
      const int maxBarsBack = 500;
      m_prevTop          = 0.0;
      m_prevBottom       = 0.0;
      m_prevTop2         = 0.0;
      m_prevBottom2      = 0.0;
      m_prevTopIndex     = -1;
      m_prevBottomIndex  = -1;
      m_prevTop2Index    = -1;
      m_prevBottom2Index = -1;

      int barsAvailable = Bars(_Symbol, m_tf);
      if(barsAvailable < startBar + 2) {
         return(false);
      }
      int maxIndex = MathMin(barsAvailable - 1, startBar + maxBarsBack - 1);

      // Determine starting side: is the start candle above or below its Donchian middle?
      double startDonchH, startDonchL;
      GetDonchianLevelsAtBar(m_tf, startBar, startDonchH, startDonchL);
      double startMid   = (startDonchH + startDonchL) * 0.5;
      double startClose = iClose(_Symbol, m_tf, startBar);
      bool   startAbove = (startClose >= startMid);

      // index1: left boundary of the current search segment
      // index2: right boundary, set when a swing-high/low candle is detected
      int index1       = startBar;
      int phase        = 0;   // stops at 4 — two tops + two bottoms
      int topsFound    = 0;
      int bottomsFound = 0;

      // Trigger candidates (lastTriggerBar) are only tracked after this point,
      // so bars in the initial home-side zone (the skip zone) are ignored.
      const int crossThreshold = 3;
      int  otherSideCount     = 0;
      bool crossedToOtherSide = false;
      int  firstSideCount     = 0;
      bool crossedToFirstSide = false;
      bool onOtherSide = false;
      int lastOtherSideIndex = -1;
      bool satisfied = false;
      int lastSatisfiedIndex = -1;
      for(int i = startBar + 1; i <= maxIndex && phase < 4; i++) {
         datetime t   = iTime(_Symbol,   m_tf, i);
         double donchH, donchL;
         GetDonchianLevelsAtBar(m_tf, i, donchH, donchL);
         double donchMid = (donchH + donchL) * 0.5;
         double barOpen  = iOpen(_Symbol,  m_tf, i);
         double barClose = iClose(_Symbol, m_tf, i);
         double barHigh  = iHigh(_Symbol,  m_tf, i);
         double barLow   = iLow(_Symbol,   m_tf, i);

         // Even phases look for a swing high (which reveals a bottom between index1 and the trigger).
         // Odd phases look for a swing low (which reveals a top between index1 and the trigger).
         // The parity flips depending on whether we started above or below the middle.
         bool lookForSwingHigh = startAbove ? (phase % 2 == 0) : (phase % 2 == 1);

         // "Other side" means the bar is on the opposite side of the Donchian middle from
         // what we are currently looking for.  For a swing-high search the other side is
         // BELOW the middle (open OR close below = counts); for a swing-low search it is ABOVE.
         // At least crossThreshold of these bars must be seen before any trigger is accepted.
         bool onOtherSide = lookForSwingHigh
                          ? (barClose < donchMid || barOpen < donchMid)   // below mid = other side when looking for swing high
                          : (barClose > donchMid || barOpen > donchMid);  // above mid = other side when looking for swing low
         
         // ── Other-side accumulation ──────────────────────────────────────────────────────────
         if (onOtherSide) {
            if(!crossedToOtherSide) {
               // check consecutive candle index
               if (lastOtherSideIndex==-1 || lastOtherSideIndex == i-1) {
                  lastOtherSideIndex = i;
                  otherSideCount++;  // count each bar whose open or close is on the other side
                  if(otherSideCount >= crossThreshold) crossedToOtherSide = true;  // threshold met: now accept triggers
               } else {
                  // reset the counter
                  otherSideCount = 0;
                  lastOtherSideIndex=-1 ;
               }
            }
         }

         bool pivotFound  = false;
         int  pivotIndex2 = -1;

         // ── Pivot detection ───────────────────────────────────────────────────────────────────
         if(crossedToOtherSide) {
            // A "satisfied" bar is the actual trigger candle.
            // For a swing-high search: close back above the middle AND high touching the upper channel.
            // For a swing-low search: close back below the middle AND low touching the lower channel.
            bool satisfied = lookForSwingHigh
                        ? (barClose > donchMid || barOpen > donchMid)   // swing-high trigger
                        : (barClose < donchMid || barOpen < donchMid);  // swing-low trigger 
            if (satisfied) {
               if(!crossedToFirstSide) {
                  // check consecutive candle index
                  if (lastSatisfiedIndex==-1 || lastSatisfiedIndex == i-1) {
                     lastSatisfiedIndex = i;
                     firstSideCount++;  // count each bar whose open or close is on the first side
                     if(firstSideCount >= crossThreshold) crossedToFirstSide = true;  
                  } else {
                     // reset the counter
                     firstSideCount = 0;
                     lastSatisfiedIndex = -1;
                  }
               }
            }
                        
            if(crossedToFirstSide) {
               pivotFound  = true;
               pivotIndex2 = i;  
            }
         }
         // ── Pivot processing ──────────────────────────────────────────────────────────────────
         if(pivotFound) {
            if(lookForSwingHigh) {
               // Swing-high found: the BOTTOM of the price move is the lowest close
               // in the segment [index1 .. pivotIndex2].
               double minClose = iClose(_Symbol, m_tf, index1);
               int    minIdx   = index1;
               for(int j = index1 + 1; j <= pivotIndex2; j++) {
                  double c = iClose(_Symbol, m_tf, j);
                  if(c < minClose) { // track minimum close
                     minClose = c; 
                     minIdx = j; 
                  }  
               }
               if(bottomsFound == 0) { // most recent bottom
                  m_prevBottom  = minClose; 
                  m_prevBottomIndex  = minIdx; 
               }  
               else { // second bottom
                  m_prevBottom2 = minClose; 
                  m_prevBottom2Index = minIdx;
               }  
               
               bottomsFound++;
               index1 = minIdx;  // advance left boundary to the bottom bar
            } else {
               // Swing-low found: the TOP of the price move is the highest close
               // in the segment [index1 .. pivotIndex2].
               double maxClose = iClose(_Symbol, m_tf, index1);
               int    maxIdx   = index1;
               for(int j = index1 + 1; j <= pivotIndex2; j++) {
                  double c = iClose(_Symbol, m_tf, j);
                  if(c > maxClose) {  // track maximum close
                     maxClose = c; 
                     maxIdx = j; 
                  } 
               }
               if(topsFound == 0) {  // most recent top
                  m_prevTop  = maxClose; 
                  m_prevTopIndex  = maxIdx; 
               } 
               else {  // second top
                  m_prevTop2 = maxClose; 
                  m_prevTop2Index = maxIdx; 
               } 
               topsFound++;
               index1 = maxIdx;  // advance left boundary to the top bar
            }
            phase++;             // move to the next phase (alternates swing-high/swing-low search)
            firstSideCount     = 0;  
            otherSideCount     = 0;      // reset other-side bar counter
            crossedToOtherSide = false;  // reset: need crossThreshold fresh other-side bars again
            crossedToFirstSide = false;
            lastSatisfiedIndex = -1;
            lastOtherSideIndex = -1;
            onOtherSide = false;
          
            // move the index back to the pivot candle
            i = index1;
         }
      }
      return(m_prevTop > 0.0 && m_prevBottom > 0.0);
   }

   // Readable one-line summary: timeframe, state, prevTop, prevBottom, revisited and at-level flags.
   string ToString() const
   {
      string tfName = "?";
      if(m_tf == PERIOD_M1) {
         tfName = "M1";
      }
      else if(m_tf == PERIOD_M5) {
         tfName = "M5";
      }
      else {
         tfName = IntegerToString((int)m_tf);
      }
      string stateStr = (m_state == 0 ? "range" : (m_state > 0 ? "bullish" : "bearish"));
      return(StringFormat("state: %s tf=%s pTop=%.5f pBtm=%.5f topRevd=%s btmRevd=%s atPTop=%s atPBtm=%s",
                          stateStr, tfName, m_prevTop, m_prevBottom,
                          (IsPreviousTopRevisited() ? "1" : "0"), (IsPreviousBottomRevisited() ? "1" : "0"),
                          (IsAtPreviousTop() ? "1" : "0"), (IsAtPreviousBottom() ? "1" : "0")));
   }
};
//+------------------------------------------------------------------+
