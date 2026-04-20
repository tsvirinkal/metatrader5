//+------------------------------------------------------------------+
//| Tops-N-Bottoms.mq5                                                |
//| Plots every swing top (red ▼) and swing bottom (lime ▲) found   |
//| by chaining ComputePrevTopAndBottom() across history.            |
//+------------------------------------------------------------------+
#property copyright "Viktor Tsvirinkal"
#property version   "1.00"
#property indicator_chart_window
#property indicator_buffers 2
#property indicator_plots   2

#property indicator_label1  "Top"
#property indicator_type1   DRAW_ARROW
#property indicator_color1  clrRed
#property indicator_style1  STYLE_SOLID
#property indicator_width1  2

#property indicator_label2  "Bottom"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  clrLime
#property indicator_style2  STYLE_SOLID
#property indicator_width2  2

#include <ChartState.mqh>

input ENUM_TIMEFRAMES InpTimeframe   = PERIOD_CURRENT; // Timeframe
input int             InpDonchianLen = 20;             // Donchian period
input int             InpMaxBarsBack = 5000;            // Bars to scan

double bufTops[];
double bufBots[];

ChartState      *g_state      = NULL;
ENUM_TIMEFRAMES  g_tf;
datetime         g_lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit() {
   g_tf = (InpTimeframe == PERIOD_CURRENT) ? Period() : InpTimeframe;

   SetIndexBuffer(0, bufTops, INDICATOR_DATA);
   SetIndexBuffer(1, bufBots, INDICATOR_DATA);

   PlotIndexSetInteger(0, PLOT_ARROW, 234);   // ▼ tops
   PlotIndexSetInteger(1, PLOT_ARROW, 233);   // ▲ bottoms
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   PlotIndexSetDouble(1, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   PlotIndexSetInteger(0, PLOT_ARROW_SHIFT, -10);
   PlotIndexSetInteger(1, PLOT_ARROW_SHIFT,  10);

   g_state = new ChartState(g_tf, InpDonchianLen);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   delete g_state;
   g_state = NULL;
}

//+------------------------------------------------------------------+
// Convert a series shift on g_tf to a zero-based chronological buffer index.
int ShiftToBufferIndex(int shift, int rates_total) {
   datetime t = iTime(_Symbol, g_tf, shift);
   if(t == 0) return(-1);
   int bi = iBarShift(_Symbol, PERIOD_CURRENT, t, true);
   if(bi < 0 || bi >= rates_total) return(-1);
   return(rates_total - 1 - bi);
}

//+------------------------------------------------------------------+
void AppendTop(int idx, double prc, int &outIdx[], double &outPrc[]) {
   int n = ArraySize(outIdx);
   ArrayResize(outIdx, n + 1);
   ArrayResize(outPrc, n + 1);
   outIdx[n] = idx;
   outPrc[n] = prc;
}

void AppendBot(int idx, double prc, int &outIdx[], double &outPrc[]) {
   int n = ArraySize(outIdx);
   ArrayResize(outIdx, n + 1);
   ArrayResize(outPrc, n + 1);
   outIdx[n] = idx;
   outPrc[n] = prc;
}

// Collect all tops and bottoms by chaining ComputePrevTopAndBottom().
// Each call returns up to 4 pivots (prevTop, prevBottom, prevTop2,
// prevBottom2); we harvest all 4 and advance past the oldest one.
void FindAllPivots(int maxBarsBack,
                   int &outTopIndices[], double &outTopPrices[],
                   int &outBotIndices[], double &outBotPrices[]) {
   ArrayResize(outTopIndices, 0);  ArrayResize(outTopPrices,  0);
   ArrayResize(outBotIndices, 0);  ArrayResize(outBotPrices,  0);

   int barsAvail = Bars(_Symbol, g_tf);
   int maxBar    = barsAvail-1;//MathMin(barsAvail - 1, maxBarsBack);
   int startBar  = 1;

   while(startBar <= maxBar) {
      g_state.ComputePrevTopAndBottom(startBar);
      datetime t   = iTime(_Symbol,   g_tf, startBar);
      double top1  = g_state.GetPrevTop();
      double bot1  = g_state.GetPrevBottom();
      double top2  = g_state.GetPrevTop2();
      double bot2  = g_state.GetPrevBottom2();
      int    topI1 = g_state.GetPrevTopIndex();
      int    botI1 = g_state.GetPrevBottomIndex();
      int    topI2 = g_state.GetPrevTop2Index();
      int    botI2 = g_state.GetPrevBottom2Index();

      if(top1 <= 0.0 && bot1 <= 0.0) break;
//      Print(TimeToString(t)+" top="+DoubleToString(top1,_Digits)+",bottom="+DoubleToString(bot1,_Digits)+", topT="+TimeToString(iTime(_Symbol,  g_tf, topI1))+", botT="+TimeToString(iTime(_Symbol,  g_tf, botI1)));
      if(top1 > 0.0 && topI1 >= 0) AppendTop(topI1, top1, outTopIndices, outTopPrices);
      if(bot1 > 0.0 && botI1 >= 0) AppendBot(botI1, bot1, outBotIndices, outBotPrices);
      if(top2 > 0.0 && topI2 >= 0) AppendTop(topI2, top2, outTopIndices, outTopPrices);
      if(bot2 > 0.0 && botI2 >= 0) AppendBot(botI2, bot2, outBotIndices, outBotPrices);

      int oldestIdx = MathMax(MathMax(topI1, botI1) , MathMax(topI2, botI2));
      if(oldestIdx <= startBar) {
         break;
      }
      startBar = oldestIdx;
   }
}

//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[]) {
   if(rates_total < 2) return(0);

   datetime barTime = iTime(_Symbol, g_tf, 1);
   if(barTime == g_lastBarTime && prev_calculated > 0) return(rates_total);
   g_lastBarTime = barTime;

   ArrayInitialize(bufTops, EMPTY_VALUE);
   ArrayInitialize(bufBots, EMPTY_VALUE);

   int    topIdx[];  double topPrc[];
   int    botIdx[];  double botPrc[];

   FindAllPivots(InpMaxBarsBack, topIdx, topPrc, botIdx, botPrc);

   for(int i = 0; i < ArraySize(topIdx); i++) {
      int bi = ShiftToBufferIndex(topIdx[i], rates_total);
      if(bi >= 0) bufTops[bi] = topPrc[i];
   }
   for(int i = 0; i < ArraySize(botIdx); i++) {
      int bi = ShiftToBufferIndex(botIdx[i], rates_total);
      if(bi >= 0) bufBots[bi] = botPrc[i];
   }

   return(rates_total);
}
//+------------------------------------------------------------------+
