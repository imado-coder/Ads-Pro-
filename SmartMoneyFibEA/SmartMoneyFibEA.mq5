//+------------------------------------------------------------------+
//|                                              SmartMoneyFibEA.mq5 |
//|   Trades the Fibonacci OTE zone (0.618-0.786) after a break of    |
//|   structure: red box = short, green box = long.                   |
//|   Rules decide the setup, an optional Claude review can veto it   |
//|   or scale its risk inside hard limits.                           |
//+------------------------------------------------------------------+
#property copyright "Ads-Pro"
#property version   "2.10"
#property description "Smart Money Fibonacci OTE EA: BOS -> 0.618-0.786 retracement -> trade with the trend."
#property description "Confidence score, news filter, portfolio risk cap, push notifications, optional Claude AI review."

#include <Trade\Trade.mqh>

//--- enums
enum ENUM_ENTRY_MODE
  {
   ENTRY_LIMIT   = 0, // Limit order at the entry level
   ENTRY_CONFIRM = 1  // Market order after a rejection candle in the zone
  };

enum ENUM_TRADE_DIR
  {
   DIR_BOTH  = 0, // Long and short
   DIR_LONG  = 1, // Long only
   DIR_SHORT = 2  // Short only
  };

enum ENUM_STRUCT_MODE
  {
   STRUCT_INDICATOR = 0, // Same as the TradingView indicator (pivot HH / LL shift)
   STRUCT_CLOSE_BOS = 1  // Close beyond the last swing (v2 logic)
  };

enum ENUM_AI_FAIL
  {
   AI_FAIL_RULES = 0, // Trade by the rules
   AI_FAIL_SKIP  = 1  // Skip the setup
  };

//--- inputs
input group "=== Strategy (match your indicator) ==="
input ENUM_STRUCT_MODE InpStructMode   = STRUCT_INDICATOR; // Structure logic
input int             InpPivotLen      = 10;          // Swing pivot length (indicator: 10)
input double          InpZoneLow       = 0.618;       // OTE lower level
input double          InpZoneHigh      = 0.786;       // OTE upper level
input ENUM_ENTRY_MODE InpEntryMode     = ENTRY_LIMIT; // Entry mode
input double          InpEntryLevel    = 0.618;       // Limit entry fib level
input double          InpTPLevel       = 0.0;         // TP fib level (0 = swing extreme, -0.272 = extension)
input double          InpSLAtrBuffer   = 0.10;        // SL buffer beyond fib 1 (x ATR)
input double          InpMinRR         = 1.2;         // Minimum reward:risk
input double          InpMinLegAtr     = 2.0;         // Minimum leg size (x ATR)
input int             InpAtrPeriod     = 14;          // ATR period
input int             InpLookback      = 800;         // Bars scanned for structure
input ENUM_TRADE_DIR  InpDirection     = DIR_BOTH;    // Allowed directions
input ENUM_TIMEFRAMES InpTrendTF       = PERIOD_CURRENT; // Hard higher-TF trend filter (CURRENT = off)

input group "=== Confidence score (0-100) ==="
input int             InpMinScore      = 45;          // Skip setups below this score
input int             InpHighScore     = 75;          // High-confidence score
input int             InpPrimeStartHour = 9;          // Prime session start (server time, London open)
input int             InpPrimeEndHour  = 20;          // Prime session end (server time, NY afternoon)

input group "=== Risk ==="
input double          InpRiskLowTF     = 0.5;         // Risk % on timeframes below M15
input double          InpRiskHighTF    = 1.0;         // Risk % on M15 and above
input double          InpHighScoreMult = 1.5;         // Risk multiplier for high-confidence setups
input double          InpMaxRiskPct    = 2.0;         // Hard cap risk % per trade
input double          InpFixedLot      = 0.0;         // Fixed lot (>0 overrides risk %)
input bool            InpAllowMinLot   = false;       // Use min lot if risk % gives less
input double          InpMaxDailyLossPct = 3.0;       // Stop new trades after daily loss % (0 = off)
input int             InpMaxTradesPerDay = 4;         // Max entries per day on this symbol (0 = off)
input int             InpMaxSpreadPts  = 0;           // Max spread in points (0 = off)

input group "=== Portfolio (all charts with this magic) ==="
input int             InpMaxOpenTotal  = 3;           // Max open positions on all symbols (0 = off)
input double          InpMaxTotalRiskPct = 4.0;       // Max total open risk % on all symbols (0 = off)

input group "=== Trade management ==="
input double          InpBreakEvenR    = 1.0;         // Move SL to break-even at R (0 = off)
input double          InpBEOffsetR     = 0.05;        // Break-even offset (R)
input double          InpPartialR      = 0.0;         // Partial close at R (0 = off)
input double          InpPartialPct    = 50.0;        // Partial close %
input double          InpRunnerTPLevel = -0.272;      // After partial: runner TP fib level (only if below TP level)
input double          InpTrailAtr      = 0.0;         // ATR trailing distance (0 = off)
input bool            InpStructTrail   = false;       // Trail SL behind the latest swing
input double          InpTrailStartR   = 1.5;         // Start trailing at R

input group "=== News filter (live only) ==="
input bool            InpNewsFilter    = true;        // Pause around high-impact news
input int             InpNewsBeforeMin = 30;          // Minutes before the news
input int             InpNewsAfterMin  = 30;          // Minutes after the news

input group "=== Claude AI review (live only) ==="
input bool            InpAIEnable      = false;       // Ask Claude before each new setup
input string          InpAIKey         = "";          // Anthropic API key (keep private)
input string          InpAIModel       = "claude-opus-5-5";  // Model for normal setups
input string          InpAIHighModel   = "claude-fable-5-2"; // Model for high-confidence setups
input string          InpAIEffort      = "high";      // Effort: low / medium / high / xhigh / max
input int             InpAIMinConfidence = 60;        // Skip if AI confidence is below this
input double          InpAIMinMult     = 0.25;        // Lowest risk multiplier the AI may set
input double          InpAIMaxMult     = 1.5;         // Highest risk multiplier the AI may set
input int             InpAITimeoutSec  = 180;         // Request timeout (seconds)
input int             InpAIMaxCallsDay = 30;          // Max AI requests per day on this chart
input ENUM_AI_FAIL    InpAIOnFailure   = AI_FAIL_RULES; // If the AI request fails
input bool            InpAIUseImages   = true;        // Send chart screenshots to Claude
input bool            InpAIOpenHTFChart = true;       // Open a higher-TF chart for screenshots
input int             InpShotWidth     = 1280;        // Screenshot width (px)
input int             InpShotHeight    = 720;         // Screenshot height (px)

input group "=== Shadow trader: Claude decides alone (paper only) ==="
input bool            InpShadowEnable  = false;       // Let Claude analyse and paper-trade on its own
input string          InpShadowModel   = "claude-fable-5-2"; // Model for the shadow trader
input int             InpShadowHours   = 1;           // Analyse every N hours
input bool            InpShadowPrimeOnly = true;      // Only during the prime session
input int             InpShadowExpiryBars = 24;       // Paper limit orders expire after N bars
input int             InpShadowMaxOpen = 2;           // Max open paper trades on this chart
input int             InpShadowMaxCallsDay = 16;      // Max shadow requests per day on this chart
input bool            InpShadowNotify  = false;       // Push notifications for paper trades

input group "=== Sessions (server time) ==="
input int             InpStartHour     = 0;           // Start hour
input int             InpEndHour       = 24;          // End hour
input bool            InpTradeFriday   = true;        // Trade on Friday

input group "=== General ==="
input long            InpMagic         = 20261130;    // Magic number
input bool            InpDrawZones     = true;        // Draw the zone on the chart
input bool            InpJournal       = true;        // Write CSV journal (Common\Files)
input bool            InpPushNotify    = true;        // Send push notifications to the MT5 phone app

//--- types
struct FibSetup
  {
   bool     valid;
   int      dir;          // +1 long (green box), -1 short (red box)
   double   anchor;       // fib level 1 (start of the leg)
   double   extreme;      // fib level 0 (end of the leg)
   datetime anchorTime;
   datetime extremeTime;
   bool     touched;      // entry level reached on an earlier bar after the extreme
   bool     lastBarTouch; // last closed bar reached the entry/zone
   bool     invalid;      // price went beyond fib level 1
   int      bosCount;     // consecutive breaks of structure in the same direction
   bool     sweep;        // leg origin swept liquidity above/below the previous swing
   bool     fvg;          // fair value gap inside the OTE zone
   bool     displacement; // strong candle on the break of structure
   double   lastOpen;
   double   lastClose;
  };

//--- globals
CTrade   trade;
int      atrHandle   = INVALID_HANDLE;
datetime lastBarTime = 0;
string   objPrefix;

int      g_score  = 0;     // score of the current setup
string   g_detail = "";
double   g_risk   = 0;     // risk % to use for the current setup

string   g_aiKey    = "";  // setup the AI decision below belongs to
bool     g_aiTake   = true;
int      g_aiConf   = 0;
double   g_aiMult   = 1.0;
string   g_aiReason = "";
string   g_aiModel  = "";
string   g_aiStatus = "off";

double   g_swingLow  = 0;  // latest confirmed swing low / high (structure trailing)
double   g_swingHigh = 0;
long     g_htfChart  = 0;  // higher-TF chart opened for screenshots

//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpPivotLen < 1 || InpLookback < 50 || InpRiskLowTF < 0 || InpRiskHighTF < 0 || InpMaxRiskPct <= 0)
     {
      Print("SMF: invalid inputs");
      return INIT_PARAMETERS_INCORRECT;
     }
   atrHandle = iATR(_Symbol, _Period, InpAtrPeriod);
   if(atrHandle == INVALID_HANDLE)
     {
      Print("SMF: cannot create ATR");
      return INIT_FAILED;
     }
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(50);
   objPrefix   = "SMF_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   lastBarTime = 0;
   g_htfChart  = 0;
   if((InpAIEnable || InpShadowEnable) && InpAIUseImages && InpAIOpenHTFChart && !IsTester())
      g_htfChart = ChartOpen(_Symbol, HTF1());
   if(InpAIEnable)
     {
      if(IsTester())
         Print("SMF: AI review is not available in the Strategy Tester - rules only");
      else if(StringLen(InpAIKey) < 20)
         Print("SMF: AI review enabled but the API key is missing");
      else
         Print("SMF: AI review on. Allow https://api.anthropic.com in Tools > Options > Expert Advisors > WebRequest");
     }
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, objPrefix);
   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
   if(g_htfChart > 0)
      ChartClose(g_htfChart);
   g_htfChart = 0;
   Comment("");
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   ManagePositions();
   datetime bt = iTime(_Symbol, _Period, 0);
   if(bt != 0 && bt != lastBarTime)
     {
      lastBarTime = bt;
      OnNewBar();
     }
  }

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
bool IsTester()
  {
   return MQLInfoInteger(MQL_TESTER) != 0 || MQLInfoInteger(MQL_OPTIMIZATION) != 0;
  }

int HighestIdx(const double &a[], int from, int to)
  {
   int idx = from;
   for(int k = from + 1; k <= to; k++)
      if(a[k] > a[idx])
         idx = k;
   return idx;
  }

int LowestIdx(const double &a[], int from, int to)
  {
   int idx = from;
   for(int k = from + 1; k <= to; k++)
      if(a[k] < a[idx])
         idx = k;
   return idx;
  }

// price of a fib level: 0 = extreme, 1 = anchor
double FibPrice(const FibSetup &s, double f)
  {
   return s.extreme + (s.anchor - s.extreme) * f;
  }

double NormPrice(double p)
  {
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts > 0)
      p = MathRound(p / ts) * ts;
   return NormalizeDouble(p, _Digits);
  }

int VolDigits(double step)
  {
   if(step <= 0)
      return 2;
   return (int)MathMax(0, MathCeil(-MathLog10(step) - 1e-9));
  }

double NormVolDown(double v)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0)
      step = 0.01;
   v = MathFloor(v / step + 1e-9) * step;
   return NormalizeDouble(v, VolDigits(step));
  }

double GetATR()
  {
   double buf[];
   if(CopyBuffer(atrHandle, 0, 1, 1, buf) != 1)
      return 0;
   return buf[0];
  }

double StopDistance()
  {
   long lvl = MathMax(SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL),
                      SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL));
   return lvl * _Point;
  }

string DayKey(string prefix)
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return StringFormat("%s%04d%02d%02d", prefix, dt.year, dt.mon, dt.day);
  }

void Notify(string msg)
  {
   Print("SMF: ", msg);
   if(InpPushNotify && !IsTester())
      SendNotification(StringSubstr(msg, 0, 255));
  }

string CsvSafe(string s)
  {
   StringReplace(s, ";", ",");
   StringReplace(s, "\r", " ");
   StringReplace(s, "\n", " ");
   return s;
  }

//+------------------------------------------------------------------+
//| Market structure + fib setup                                     |
//| - swing pivots with InpPivotLen bars on each side                |
//| - close above last swing high  -> bullish BOS (HH)               |
//| - close below last swing low   -> bearish BOS (LL)               |
//| - leg anchor = origin of the BOS move (fib 1)                    |
//| - leg extreme = furthest price since the anchor (fib 0)          |
//+------------------------------------------------------------------+
bool BuildSetup(ENUM_TIMEFRAMES tf, FibSetup &s, int &trend)
  {
   ZeroMemory(s);
   s.valid = false;
   trend   = 0;
   int L     = InpPivotLen;
   int avail = Bars(_Symbol, tf);
   int n     = MathMin(InpLookback, avail - 2);
   if(n < 4 * L + 10)
      return false;

   double o[], h[], l[], c[];
   datetime t[];
   if(CopyOpen(_Symbol, tf, 1, n, o) != n || CopyHigh(_Symbol, tf, 1, n, h) != n ||
      CopyLow(_Symbol, tf, 1, n, l) != n || CopyClose(_Symbol, tf, 1, n, c) != n ||
      CopyTime(_Symbol, tf, 1, n, t) != n)
      return false;
   // arrays are oldest -> newest, index n-1 = last closed bar

   double lastPH = 0, lastPL = 0;
   int    lastPHi = -1, lastPLi = -1;
   bool   phBroken = true, plBroken = true;
   int    anchorI = -1, bosBar = -1, bosCount = 0;
   int    phIdx[];
   int    nPH = 0;
   ArrayResize(phIdx, 0, 64);
   int    plIdx[];
   int    nPL = 0;
   ArrayResize(plIdx, 0, 64);

   int ei = -1;
   // indicator-mode state (mirrors the TradingView script)
   double prevSH = 0, prevSL = 0, aHigh = 0, aLow = 0;
   int    aHighI = -1, aLowI = -1;
   bool   hasSH = false, hasSL = false, hasPrevSH = false, hasPrevSL = false;

   for(int j = 0; j < n; j++)
     {
      int i = j - L; // candidate pivot confirmed at bar j
      bool isH = false, isL = false;
      if(i >= L)
        {
         isH = true; isL = true;
         for(int k = i - L; k <= i + L && (isH || isL); k++)
           {
            if(k == i)
               continue;
            if(k < i)
              {
               if(h[k] >= h[i]) isH = false;
               if(l[k] <= l[i]) isL = false;
              }
            else
              {
               if(h[k] > h[i]) isH = false;
               if(l[k] < l[i]) isL = false;
              }
           }
         if(isH)
           {
            ArrayResize(phIdx, nPH + 1, 64); phIdx[nPH++] = i;
           }
         if(isL)
           {
            ArrayResize(plIdx, nPL + 1, 64); plIdx[nPL++] = i;
           }
        }

      if(InpStructMode == STRUCT_INDICATOR)
        {
         //--- swing bookkeeping: prev <- last <- new pivot
         if(isH) { prevSH = lastPH; hasPrevSH = hasSH; lastPH = h[i]; lastPHi = i; hasSH = true; }
         if(isL) { prevSL = lastPL; hasPrevSL = hasSL; lastPL = l[i]; lastPLi = i; hasSL = true; }
         bool bull = false, bear = false;
         //--- trend shift: higher pivot high / lower pivot low
         if(isH && hasPrevSH && h[i] > prevSH && trend <= 0 && hasSL)
           {
            bull = true; trend = 1; bosCount = 1; bosBar = j;
            aLow = lastPL; aLowI = lastPLi; aHigh = h[i]; aHighI = i;
           }
         if(isL && hasPrevSL && l[i] < prevSL && trend >= 0 && hasSH)
           {
            bear = true; trend = -1; bosCount = 1; bosBar = j;
            aHigh = lastPH; aHighI = lastPHi; aLow = l[i]; aLowI = i;
           }
         //--- extend the leg on new pivot extremes within the trend
         if(trend == 1 && !bull && isH && aHighI >= 0 && h[i] > aHigh)
           { aHigh = h[i]; aHighI = i; bosCount++; }
         if(trend == -1 && !bear && isL && aLowI >= 0 && l[i] < aLow)
           { aLow = l[i]; aLowI = i; bosCount++; }
         continue;
        }

      //--- v2 logic: close beyond the last swing
      if(isH) { lastPH = h[i]; lastPHi = i; phBroken = false; }
      if(isL) { lastPL = l[i]; lastPLi = i; plBroken = false; }
      if(!phBroken && c[j] > lastPH)
        {
         phBroken = true;
         bosCount = (trend == 1) ? bosCount + 1 : 1;
         trend    = 1;
         anchorI  = LowestIdx(l, lastPHi, j);
         bosBar   = j;
        }
      if(!plBroken && c[j] < lastPL)
        {
         plBroken = true;
         bosCount = (trend == -1) ? bosCount + 1 : 1;
         trend    = -1;
         anchorI  = HighestIdx(h, lastPLi, j);
         bosBar   = j;
        }
     }

   if(InpStructMode == STRUCT_INDICATOR)
     {
      if(trend == 0 || aHighI < 0 || aLowI < 0)
         return false;
      anchorI = (trend > 0) ? aLowI : aHighI;
      ei      = (trend > 0) ? aHighI : aLowI;
      if((trend > 0 && ei <= anchorI) || (trend < 0 && ei <= anchorI))
         return false;
     }
   else
     {
      if(trend == 0 || anchorI < 0)
         return false;
      ei = (trend > 0) ? HighestIdx(h, anchorI, n - 1) : LowestIdx(l, anchorI, n - 1);
     }

   s.dir      = trend;
   s.bosCount = bosCount;
   if(trend > 0)
     {
      s.anchor  = l[anchorI];
      s.extreme = h[ei];
     }
   else
     {
      s.anchor  = h[anchorI];
      s.extreme = l[ei];
     }
   s.anchorTime  = t[anchorI];
   s.extremeTime = t[ei];
   if(MathAbs(s.extreme - s.anchor) < _Point)
      return false;

   //--- liquidity sweep: the leg origin took the previous swing and closed back inside
   if(trend < 0)
     {
      for(int q = nPH - 1; q >= 0; q--)
        {
         int pi = phIdx[q];
         if(pi >= anchorI) continue;
         if(anchorI - pi > 200) break;
         if(h[pi] < h[anchorI])
            s.sweep = (c[anchorI] < h[pi]);
         break;
        }
     }
   else
     {
      for(int q = nPL - 1; q >= 0; q--)
        {
         int pi = plIdx[q];
         if(pi >= anchorI) continue;
         if(anchorI - pi > 200) break;
         if(l[pi] > l[anchorI])
            s.sweep = (c[anchorI] > l[pi]);
         break;
        }
     }

   //--- displacement: large, full-bodied candle on the break of structure
   if(bosBar >= 21)
     {
      double sum = 0;
      for(int k = bosBar - 20; k < bosBar; k++)
         sum += h[k] - l[k];
      double avg = sum / 20.0;
      double rg  = h[bosBar] - l[bosBar];
      s.displacement = (avg > 0 && rg >= 1.5 * avg && MathAbs(c[bosBar] - o[bosBar]) >= 0.6 * rg);
     }

   //--- fair value gap inside the OTE zone (created during the leg)
   double zA = FibPrice(s, InpZoneLow), zB = FibPrice(s, InpZoneHigh);
   double zLo = MathMin(zA, zB), zHi = MathMax(zA, zB);
   for(int k = anchorI + 1; k < ei && k + 1 <= n - 1; k++)
     {
      bool gap;
      double top, bot;
      if(trend < 0) { gap = (l[k - 1] > h[k + 1]); top = l[k - 1]; bot = h[k + 1]; }
      else          { gap = (h[k - 1] < l[k + 1]); top = l[k + 1]; bot = h[k - 1]; }
      if(gap && top >= zLo && bot <= zHi)
        {
         s.fvg = true;
         break;
        }
     }

   //--- has price already come back to the entry, or beyond fib 1?
   double zNear    = FibPrice(s, MathMin(InpZoneLow, InpZoneHigh));
   double touchLvl = (InpEntryMode == ENTRY_LIMIT) ? FibPrice(s, InpEntryLevel) : zNear;
   for(int k = ei + 1; k < n; k++)
     {
      bool beyond = (trend < 0) ? (h[k] >= s.anchor) : (l[k] <= s.anchor);
      if(beyond)
         s.invalid = true;
      bool hit = (trend < 0) ? (h[k] >= touchLvl) : (l[k] <= touchLvl);
      if(hit)
        {
         if(k < n - 1) s.touched = true;
         else          s.lastBarTouch = true;
        }
     }
   s.lastOpen  = o[n - 1];
   s.lastClose = c[n - 1];
   s.valid     = !s.invalid;
   return s.valid;
  }

// latest confirmed swing low / high on the chart timeframe
void UpdateSwingCache()
  {
   int L = InpPivotLen;
   int n = MathMin(400, Bars(_Symbol, _Period) - 2);
   if(n < 2 * L + 3) return;
   double h[], l[];
   if(CopyHigh(_Symbol, _Period, 1, n, h) != n || CopyLow(_Symbol, _Period, 1, n, l) != n) return;
   g_swingLow = 0;
   g_swingHigh = 0;
   for(int i = n - 1 - L; i >= L && (g_swingLow == 0 || g_swingHigh == 0); i--)
     {
      bool isH = true, isL = true;
      for(int k = i - L; k <= i + L; k++)
        {
         if(k == i) continue;
         if(h[k] > h[i]) isH = false;
         if(l[k] < l[i]) isL = false;
        }
      if(isH && g_swingHigh == 0) g_swingHigh = h[i];
      if(isL && g_swingLow == 0)  g_swingLow  = l[i];
     }
  }

//+------------------------------------------------------------------+
//| Filters                                                          |
//+------------------------------------------------------------------+
bool DirectionAllowed(int dir)
  {
   if(InpDirection == DIR_LONG  && dir < 0) return false;
   if(InpDirection == DIR_SHORT && dir > 0) return false;
   return true;
  }

bool HigherTFAgrees(int dir)
  {
   if(InpTrendTF == PERIOD_CURRENT || InpTrendTF == _Period)
      return true;
   FibSetup hs;
   int ht = 0;
   BuildSetup(InpTrendTF, hs, ht);
   return ht == dir;
  }

// next higher timeframe used for trend confirmation
ENUM_TIMEFRAMES NextTF(ENUM_TIMEFRAMES tf)
  {
   int sec = PeriodSeconds(tf);
   if(sec < 1800)   return PERIOD_H1;  // M1..M20 -> H1
   if(sec < 3600)   return PERIOD_H4;  // M30     -> H4
   if(sec < 14400)  return PERIOD_H4;  // H1..H3  -> H4
   if(sec < 86400)  return PERIOD_D1;  // H4..H12 -> D1
   if(sec < 604800) return PERIOD_W1;  // D1      -> W1
   return PERIOD_MN1;
  }

ENUM_TIMEFRAMES HTF1()
  {
   return (InpTrendTF != PERIOD_CURRENT && InpTrendTF != _Period) ? InpTrendTF : NextTF(_Period);
  }

int TrendOn(ENUM_TIMEFRAMES tf)
  {
   FibSetup hs;
   int ht = 0;
   BuildSetup(tf, hs, ht);
   return ht;
  }

bool InPrimeSession()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(InpPrimeStartHour <= InpPrimeEndHour)
      return dt.hour >= InpPrimeStartHour && dt.hour < InpPrimeEndHour;
   return dt.hour >= InpPrimeStartHour || dt.hour < InpPrimeEndHour;
  }

// planned reward:risk using the fib entry level
double PlannedRR(const FibSetup &s, double atr)
  {
   double entry = FibPrice(s, InpEntryLevel);
   double sl    = FibPrice(s, 1.0) - s.dir * atr * InpSLAtrBuffer;
   double tp    = FibPrice(s, InpTPLevel);
   double risk  = (entry - sl) * s.dir;
   if(risk <= 0) return 0;
   return (tp - entry) * s.dir / risk;
  }

// confluence score 0-100
//  higher TF #1 25 | higher TF #2 10 | strong leg 10 | RR>=2 10 (>=1.5 5) | 2+ BOS 10
//  prime session 5 | liquidity sweep 10 | FVG in zone 10 | displacement 10
int ConfidenceScore(const FibSetup &s, double atr, string &detail)
  {
   int sc = 0;
   detail = "";
   ENUM_TIMEFRAMES tf1 = HTF1();
   ENUM_TIMEFRAMES tf2 = NextTF(tf1);
   if(TrendOn(tf1) == s.dir) { sc += 25; detail += "HTF1 "; }
   if(TrendOn(tf2) == s.dir) { sc += 10; detail += "HTF2 "; }
   if(atr > 0 && MathAbs(s.extreme - s.anchor) >= 3.0 * atr) { sc += 10; detail += "Leg "; }
   double rr = PlannedRR(s, atr);
   if(rr >= 2.0)      { sc += 10; detail += "RR2 "; }
   else if(rr >= 1.5) { sc += 5;  detail += "RR1.5 "; }
   if(s.bosCount >= 2) { sc += 10; detail += "BOSx" + IntegerToString(s.bosCount) + " "; }
   if(InPrimeSession()) { sc += 5;  detail += "Session "; }
   if(s.sweep)          { sc += 10; detail += "Sweep "; }
   if(s.fvg)            { sc += 10; detail += "FVG "; }
   if(s.displacement)   { sc += 10; detail += "Disp "; }
   return sc;
  }

// risk % from timeframe + confidence, never above the hard cap
double RiskForScore(int score)
  {
   double base = (PeriodSeconds(_Period) >= 900) ? InpRiskHighTF : InpRiskLowTF;
   if(score >= InpHighScore)
      base *= InpHighScoreMult;
   return MathMin(base, InpMaxRiskPct);
  }

bool SessionOK()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(!InpTradeFriday && dt.day_of_week == 5)
      return false;
   if(InpStartHour <= InpEndHour)
      return dt.hour >= InpStartHour && dt.hour < InpEndHour;
   return dt.hour >= InpStartHour || dt.hour < InpEndHour; // overnight session
  }

// true when the symbol's trading session is open right now
bool MarketOpenNow()
  {
   datetime now = TimeTradeServer();
   if(now == 0) now = TimeCurrent();
   MqlDateTime dt;
   TimeToStruct(now, dt);
   int secs = dt.hour * 3600 + dt.min * 60 + dt.sec;
   datetime from, to;
   bool any = false;
   for(uint k = 0; k < 10; k++)
     {
      if(!SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)dt.day_of_week, k, from, to))
         break;
      any = true;
      int f = (int)(from % 86400), t = (int)(to % 86400);
      if(to - from >= 86400) return true;
      if(f <= t ? (secs >= f && secs < t) : (secs >= f || secs < t))
         return true;
     }
   return !any && dt.day_of_week != 0 && dt.day_of_week != 6;
  }

bool SpreadOK()
  {
   if(InpMaxSpreadPts <= 0)
      return true;
   return SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) <= InpMaxSpreadPts;
  }

bool DailyLimitHit()
  {
   if(InpMaxDailyLossPct <= 0)
      return false;
   string key = DayKey("SMF_DAY_");
   if(!GlobalVariableCheck(key))
      GlobalVariableSet(key, AccountInfoDouble(ACCOUNT_BALANCE));
   double start = GlobalVariableGet(key);
   bool hit = AccountInfoDouble(ACCOUNT_EQUITY) <= start * (1.0 - InpMaxDailyLossPct / 100.0);
   if(hit)
     {
      string nk = DayKey("SMF_DLN_");
      if(!GlobalVariableCheck(nk))
        {
         GlobalVariableSet(nk, 1);
         Notify(StringFormat("Daily loss limit %.1f%% reached - no new trades today", InpMaxDailyLossPct));
        }
     }
   return hit;
  }

int TradesToday()
  {
   datetime dayStart = iTime(_Symbol, PERIOD_D1, 0);
   if(!HistorySelect(dayStart, TimeCurrent() + 60))
      return 0;
   int cnt = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN) cnt++;
     }
   return cnt;
  }

// high-impact news for the symbol's currencies within the window
bool NewsBlocked(string &evName)
  {
   evName = "";
   if(!InpNewsFilter || IsTester())
      return false;
   datetime now = TimeTradeServer();
   string curs[2];
   curs[0] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE);
   curs[1] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT);
   for(int c = 0; c < 2; c++)
     {
      if(curs[c] == "" || (c == 1 && curs[1] == curs[0]))
         continue;
      MqlCalendarValue vals[];
      int cnt = CalendarValueHistory(vals, now - InpNewsAfterMin * 60, now + InpNewsBeforeMin * 60, NULL, curs[c]);
      for(int i = 0; i < cnt; i++)
        {
         MqlCalendarEvent ev;
         if(CalendarEventById(vals[i].event_id, ev) && ev.importance == CALENDAR_IMPORTANCE_HIGH)
           {
            evName = curs[c] + " " + ev.name;
            return true;
           }
        }
     }
   return false;
  }

// upcoming high-impact news (for the AI context)
string UpcomingNews(int hoursAhead)
  {
   if(IsTester())
      return "unknown (tester)";
   datetime now = TimeTradeServer();
   string out = "";
   string curs[2];
   curs[0] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE);
   curs[1] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT);
   for(int c = 0; c < 2; c++)
     {
      if(curs[c] == "" || (c == 1 && curs[1] == curs[0]))
         continue;
      MqlCalendarValue vals[];
      int cnt = CalendarValueHistory(vals, now, now + hoursAhead * 3600, NULL, curs[c]);
      for(int i = 0; i < cnt; i++)
        {
         MqlCalendarEvent ev;
         if(CalendarEventById(vals[i].event_id, ev) && ev.importance == CALENDAR_IMPORTANCE_HIGH)
            out += StringFormat("%s %s in %d min; ", curs[c], ev.name, (int)((vals[i].time - now) / 60));
        }
     }
   return (out == "") ? "none" : out;
  }

//+------------------------------------------------------------------+
//| Orders / positions                                               |
//+------------------------------------------------------------------+
bool HasPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic && PositionGetString(POSITION_SYMBOL) == _Symbol)
         return true;
     }
   return false;
  }

int OpenPositionsTotal()
  {
   int cnt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic)
         cnt++;
     }
   return cnt;
  }

// money at risk (to SL) of all positions and pending orders with this magic, in % of equity
double OpenRiskPct(ulong excludeOrder)
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq <= 0) return 0;
   double sum = 0, pl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0) continue;
      ENUM_ORDER_TYPE ot = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      if(OrderCalcProfit(ot, PositionGetString(POSITION_SYMBOL), PositionGetDouble(POSITION_VOLUME),
                         PositionGetDouble(POSITION_PRICE_OPEN), sl, pl) && pl < 0)
         sum += -pl;
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || tk == excludeOrder || OrderGetInteger(ORDER_MAGIC) != InpMagic) continue;
      double sl = OrderGetDouble(ORDER_SL);
      if(sl <= 0) continue;
      ENUM_ORDER_TYPE t = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      ENUM_ORDER_TYPE ot = (t == ORDER_TYPE_BUY_LIMIT || t == ORDER_TYPE_BUY_STOP || t == ORDER_TYPE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      if(OrderCalcProfit(ot, OrderGetString(ORDER_SYMBOL), OrderGetDouble(ORDER_VOLUME_CURRENT),
                         OrderGetDouble(ORDER_PRICE_OPEN), sl, pl) && pl < 0)
         sum += -pl;
     }
   return sum / eq * 100.0;
  }

ulong FindPending()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpMagic || OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_SELL_LIMIT)
         return tk;
     }
   return 0;
  }

void DeletePending(ulong tk)
  {
   if(tk > 0 && !trade.OrderDelete(tk))
      PrintFormat("SMF: delete order %I64u failed: %s", tk, trade.ResultRetcodeDescription());
  }

double CalcLots(int dir, double entry, double sl, double riskPct)
  {
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lots;
   if(InpFixedLot > 0)
      lots = InpFixedLot;
   else
     {
      double risk = AccountInfoDouble(ACCOUNT_EQUITY) * riskPct / 100.0;
      double pl   = 0;
      ENUM_ORDER_TYPE ot = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      if(!OrderCalcProfit(ot, _Symbol, 1.0, entry, sl, pl) || pl >= 0)
         return 0;
      lots = risk / MathAbs(pl);
     }
   lots = NormVolDown(lots);
   if(lots < vmin)
     {
      if(!InpAllowMinLot)
        {
         PrintFormat("SMF: lot %.4f below minimum %.2f for %.2f%% risk - trade skipped", lots, vmin, riskPct);
         return 0;
        }
      lots = vmin;
     }
   lots = MathMin(lots, vmax);

   double margin = 0;
   ENUM_ORDER_TYPE mt = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(OrderCalcMargin(mt, _Symbol, lots, entry, margin) && margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
     {
      Print("SMF: not enough free margin - trade skipped");
      return 0;
     }
   return lots;
  }

void RememberFib(const FibSetup &s, ulong orderTicket)
  {
   if(orderTicket == 0) return;
   string id = IntegerToString((long)orderTicket);
   GlobalVariableSet("SMF_A_" + id, s.anchor);
   GlobalVariableSet("SMF_E_" + id, s.extreme);
  }

void LogSetup(const FibSetup &s, string kind, double lots, double entry, double sl, double tp, double rr)
  {
   if(!InpJournal) return;
   int fh = FileOpen("SMF_setups.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(fh == INVALID_HANDLE) return;
   if(FileSize(fh) == 0)
      FileWriteString(fh, "time;symbol;tf;kind;dir;lots;entry;sl;tp;rr;fib1;fib0;score;risk_pct;confluence;ai_model;ai_conf;ai_mult;ai_reason\r\n");
   FileSeek(fh, 0, SEEK_END);
   FileWriteString(fh, StringFormat("%s;%s;%s;%s;%s;%.2f;%s;%s;%s;%.2f;%s;%s;%d;%.2f;%s;%s;%d;%.2f;%s\r\n",
                   TimeToString(TimeCurrent()), _Symbol, EnumToString(_Period), kind,
                   (s.dir > 0 ? "LONG" : "SHORT"), lots,
                   DoubleToString(entry, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), rr,
                   DoubleToString(s.anchor, _Digits), DoubleToString(s.extreme, _Digits),
                   g_score, g_risk, g_detail, g_aiModel, g_aiConf, g_aiMult, CsvSafe(g_aiReason)));
   FileClose(fh);
  }

// market entry at current price
void EnterMarket(const FibSetup &s, double atr)
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double price = (s.dir > 0) ? tk.ask : tk.bid;
   double sl    = NormPrice(FibPrice(s, 1.0) - s.dir * atr * InpSLAtrBuffer);
   double tp    = NormPrice(FibPrice(s, InpTPLevel));
   double risk  = (price - sl) * s.dir;
   double rew   = (tp - price) * s.dir;
   if(risk <= StopDistance() || rew <= StopDistance()) return;
   double rr = rew / risk;
   if(rr < InpMinRR) return;
   double lots = CalcLots(s.dir, price, sl, g_risk);
   if(lots <= 0) return;
   bool ok = (s.dir > 0) ? trade.Buy(lots, _Symbol, 0, sl, tp, "SMF")
                         : trade.Sell(lots, _Symbol, 0, sl, tp, "SMF");
   if(ok)
     {
      RememberFib(s, trade.ResultOrder());
      LogSetup(s, "MARKET", lots, price, sl, tp, rr);
      Notify(StringFormat("%s %s %.2f lots @ %s SL %s TP %s | score %d risk %.2f%%",
                          (s.dir > 0 ? "BUY" : "SELL"), _Symbol, lots, DoubleToString(price, _Digits),
                          DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), g_score, g_risk));
     }
   else
      PrintFormat("SMF: market entry failed: %s", trade.ResultRetcodeDescription());
  }

// limit entry at the fib entry level (or market if price is already inside the zone)
void PlaceLimit(const FibSetup &s, double atr, ulong pend)
  {
   double entry = NormPrice(FibPrice(s, InpEntryLevel));
   double sl    = NormPrice(FibPrice(s, 1.0) - s.dir * atr * InpSLAtrBuffer);
   double tp    = NormPrice(FibPrice(s, InpTPLevel));
   double rr    = (tp - entry) * s.dir / ((entry - sl) * s.dir);
   if(rr < InpMinRR)
     {
      DeletePending(pend);
      return;
     }

   // keep an identical pending order
   if(pend > 0 && OrderSelect(pend))
     {
      double half = _Point * 0.5;
      if(MathAbs(OrderGetDouble(ORDER_PRICE_OPEN) - entry) < half &&
         MathAbs(OrderGetDouble(ORDER_SL) - sl) < half &&
         MathAbs(OrderGetDouble(ORDER_TP) - tp) < half)
         return;
     }
   DeletePending(pend);

   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double cur     = (s.dir > 0) ? tk.ask : tk.bid;
   double zoneFar = FibPrice(s, MathMax(InpZoneLow, InpZoneHigh));
   double dist    = (cur - entry) * s.dir; // >0 : price still away from the entry

   if(dist <= 0)
     {
      // price is already at/through the entry level on the current bar
      bool insideZone = (s.dir > 0) ? (cur >= zoneFar) : (cur <= zoneFar);
      if(insideZone)
         EnterMarket(s, atr);
      return;
     }
   if(dist < StopDistance())
      return; // too close for a pending order, retry next bar

   double lots = CalcLots(s.dir, entry, sl, g_risk);
   if(lots <= 0) return;
   bool ok = (s.dir > 0) ? trade.BuyLimit(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "SMF")
                         : trade.SellLimit(lots, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, "SMF");
   if(ok)
     {
      RememberFib(s, trade.ResultOrder());
      LogSetup(s, "LIMIT", lots, entry, sl, tp, rr);
      Notify(StringFormat("%s LIMIT %s %.2f lots @ %s SL %s TP %s | score %d risk %.2f%%",
                          (s.dir > 0 ? "BUY" : "SELL"), _Symbol, lots, DoubleToString(entry, _Digits),
                          DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), g_score, g_risk));
     }
   else
      PrintFormat("SMF: limit order failed: %s", trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
//| Minimal JSON helpers (MQL5 has no JSON library)                  |
//+------------------------------------------------------------------+
string JsonEscape(const string s)
  {
   string r = "";
   int n = StringLen(s);
   for(int i = 0; i < n; i++)
     {
      ushort ch = StringGetCharacter(s, i);
      if(ch == '"')       r += "\\\"";
      else if(ch == '\\') r += "\\\\";
      else if(ch == '\n') r += "\\n";
      else if(ch == '\r') r += "\\r";
      else if(ch == '\t') r += "\\t";
      else if(ch < 0x20)  r += StringFormat("\\u%04x", ch);
      else                r += ShortToString(ch);
     }
   return r;
  }

bool IsWs(ushort ch)
  {
   return ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t';
  }

int HexVal(ushort ch)
  {
   if(ch >= '0' && ch <= '9') return ch - '0';
   if(ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
   if(ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
   return 0;
  }

// position of the value of "key": ... at or after 'from', -1 if none
int JsonValuePos(const string &js, const string key, int from)
  {
   string pat = "\"" + key + "\"";
   int n = StringLen(js);
   int p = StringFind(js, pat, from);
   while(p >= 0)
     {
      int i = p + StringLen(pat);
      while(i < n && IsWs(StringGetCharacter(js, i))) i++;
      if(i < n && StringGetCharacter(js, i) == ':')
        {
         i++;
         while(i < n && IsWs(StringGetCharacter(js, i))) i++;
         return i;
        }
      p = StringFind(js, pat, p + 1);
     }
   return -1;
  }

// read a JSON string starting at the opening quote; endPos = closing quote
string JsonReadString(const string &js, int pos, int &endPos)
  {
   string r = "";
   int n = StringLen(js);
   endPos = n;
   if(pos < 0 || pos >= n || StringGetCharacter(js, pos) != '"')
      return "";
   int i = pos + 1;
   while(i < n)
     {
      ushort ch = StringGetCharacter(js, i);
      if(ch == '\\' && i + 1 < n)
        {
         ushort e = StringGetCharacter(js, i + 1);
         if(e == 'n')      r += "\n";
         else if(e == 't') r += "\t";
         else if(e == 'r') r += "\r";
         else if(e == 'b' || e == 'f') { }
         else if(e == 'u' && i + 5 < n)
           {
            int code = 0;
            for(int k = 2; k <= 5; k++)
               code = code * 16 + HexVal(StringGetCharacter(js, i + k));
            r += ShortToString((ushort)code);
            i += 6;
            continue;
           }
         else
            r += ShortToString(e);
         i += 2;
         continue;
        }
      if(ch == '"')
        {
         endPos = i;
         return r;
        }
      r += ShortToString(ch);
      i++;
     }
   return r;
  }

double JsonReadNumber(const string &js, int pos)
  {
   if(pos < 0) return 0;
   int n = StringLen(js), i = pos;
   string num = "";
   while(i < n)
     {
      ushort ch = StringGetCharacter(js, i);
      if((ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.' || ch == 'e' || ch == 'E')
        {
         num += ShortToString(ch);
         i++;
        }
      else
         break;
     }
   return StringToDouble(num);
  }

string JsonGetString(const string &js, const string key)
  {
   int p = JsonValuePos(js, key, 0);
   if(p < 0) return "";
   int e;
   return JsonReadString(js, p, e);
  }

// text of the first "text" content block of a Messages API response
string ExtractTextBlock(const string &js)
  {
   int p = JsonValuePos(js, "content", 0);
   if(p < 0) return "";
   while(true)
     {
      int t = JsonValuePos(js, "type", p);
      if(t < 0) return "";
      int e;
      string ty = JsonReadString(js, t, e);
      if(ty == "text")
        {
         int v = JsonValuePos(js, "text", e);
         if(v < 0) return "";
         int e2;
         return JsonReadString(js, v, e2);
        }
      p = e + 1;
     }
   return "";
  }

//+------------------------------------------------------------------+
//| Claude review                                                    |
//+------------------------------------------------------------------+
string RatesCsv(ENUM_TIMEFRAMES tf, int count)
  {
   MqlRates r[];
   int got = CopyRates(_Symbol, tf, 1, count, r);
   if(got <= 0) return "";
   string out = "time,open,high,low,close\n";
   for(int i = 0; i < got; i++)
      out += StringFormat("%s,%s,%s,%s,%s\n", TimeToString(r[i].time),
                          DoubleToString(r[i].open, _Digits), DoubleToString(r[i].high, _Digits),
                          DoubleToString(r[i].low, _Digits), DoubleToString(r[i].close, _Digits));
   return out;
  }

string RecentResults()
  {
   if(!HistorySelect(TimeCurrent() - 30 * 86400, TimeCurrent() + 60))
      return "none";
   string out = "";
   int found = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0 && found < 8; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      out += StringFormat("%s %s %.2f; ", HistoryDealGetString(d, DEAL_SYMBOL),
                          TimeToString((datetime)HistoryDealGetInteger(d, DEAL_TIME)), p);
      found++;
     }
   return (found == 0) ? "none" : out;
  }

//+------------------------------------------------------------------+
//| Claude request (shared by the review and the shadow trader)      |
//+------------------------------------------------------------------+
// screenshot of a chart as base64 PNG
bool ShotBase64(long chartId, string file, string &b64)
  {
   b64 = "";
   if(chartId != 0)
      ChartRedraw(chartId);
   else
      ChartRedraw();
   if(!ChartScreenShot(chartId, file, InpShotWidth, InpShotHeight, ALIGN_RIGHT))
      return false;
   int fh = FileOpen(file, FILE_READ | FILE_BIN);
   if(fh == INVALID_HANDLE)
      return false;
   uchar data[];
   int sz = (int)FileSize(fh);
   FileReadArray(fh, data, 0, sz);
   FileClose(fh);
   uchar key[], res[];
   if(sz <= 0 || CryptEncode(CRYPT_BASE64, data, key, res) <= 0)
      return false;
   b64 = CharArrayToString(res, 0, WHOLE_ARRAY, CP_ACP);
   StringReplace(b64, "\r", "");
   StringReplace(b64, "\n", "");
   return StringLen(b64) > 0;
  }

string ImageBlock(const string &b64)
  {
   return "{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":\"image/png\",\"data\":\"" + b64 + "\"}}";
  }

// one Messages API request with a JSON-schema answer; inner = the JSON text of the answer
bool CallClaude(string model, string system, string userText, string schema, bool withImages,
                string &inner, string &served, string &err)
  {
   inner = ""; served = ""; err = "";
   string content = "[";
   if(withImages && InpAIUseImages)
     {
      string b64;
      string base = "smf_" + _Symbol + "_" + IntegerToString(InpMagic);
      if(ShotBase64(0, base + "_main.png", b64))
         content += ImageBlock(b64) + ",";
      if(g_htfChart > 0 && ShotBase64(g_htfChart, base + "_htf.png", b64))
         content += ImageBlock(b64) + ",";
     }
   content += "{\"type\":\"text\",\"text\":\"" + JsonEscape(userText) + "\"}]";
   string body = "{\"model\":\"" + JsonEscape(model) + "\"," +
                 "\"max_tokens\":16000," +
                 "\"fallbacks\":\"default\"," +
                 "\"output_config\":{\"effort\":\"" + JsonEscape(InpAIEffort) + "\",\"format\":{\"type\":\"json_schema\",\"schema\":" + schema + "}}," +
                 "\"system\":\"" + JsonEscape(system) + "\"," +
                 "\"messages\":[{\"role\":\"user\",\"content\":" + content + "}]}";

   char post[], result[];
   int len = StringToCharArray(body, post, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(post, len - 1); // drop the terminating zero
   string headers = "Content-Type: application/json\r\n" +
                    "x-api-key: " + InpAIKey + "\r\n" +
                    "anthropic-version: 2026-10-21\r\n" +
                    "anthropic-beta: server-side-fallback-2026-07-01\r\n";
   string resHeaders;
   ResetLastError();
   int code = WebRequest("POST", "https://api.anthropic.com/v1/messages", headers, InpAITimeoutSec * 1000, post, result, resHeaders);
   string resp = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   if(code != 200)
     {
      int le = GetLastError();
      if(code == -1 && le == 4014)
         Print("SMF: add https://api.anthropic.com to Tools > Options > Expert Advisors > Allow WebRequest");
      PrintFormat("SMF: AI request failed (HTTP %d, error %d): %s", code, le, StringSubstr(resp, 0, 300));
      err = StringFormat("error %d", code);
      return false;
     }
   string stop = JsonGetString(resp, "stop_reason");
   served = JsonGetString(resp, "model");
   inner  = ExtractTextBlock(resp);
   if(stop == "refusal" || stop == "max_tokens" || inner == "")
     {
      PrintFormat("SMF: AI gave no usable answer (stop_reason %s)", stop);
      err = "no answer (" + stop + ")";
      return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Shadow trader: Claude decides alone, paper-traded only           |
//+------------------------------------------------------------------+
struct ShadowTrade
  {
   int      dir;
   bool     filled;
   double   entry;
   double   sl;
   double   tp;
   datetime created;
   int      waited;
   int      conf;
   string   model;
   string   reason;
  };

ShadowTrade g_sh[];
datetime    g_lastShadow = 0;
string      g_shStatus   = "off";

string ShadowKey(string what)
  {
   return "SMF_SH" + what + "_" + _Symbol + "_" + IntegerToString(InpMagic);
  }

double ShadowStat(string what)
  {
   string k = ShadowKey(what);
   return GlobalVariableCheck(k) ? GlobalVariableGet(k) : 0;
  }

void ShadowLog(string ev, const ShadowTrade &t, string result, double r)
  {
   if(!InpJournal) return;
   int fh = FileOpen("SMF_shadow.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(fh == INVALID_HANDLE) return;
   if(FileSize(fh) == 0)
      FileWriteString(fh, "time;symbol;tf;event;dir;entry;sl;tp;rr;confidence;model;result;r;reason\r\n");
   FileSeek(fh, 0, SEEK_END);
   double rr = MathAbs(t.tp - t.entry) / MathMax(_Point, MathAbs(t.entry - t.sl));
   FileWriteString(fh, StringFormat("%s;%s;%s;%s;%s;%s;%s;%s;%.2f;%d;%s;%s;%.2f;%s\r\n",
                   TimeToString(TimeCurrent()), _Symbol, EnumToString(_Period), ev,
                   (t.dir > 0 ? "LONG" : (t.dir < 0 ? "SHORT" : "NONE")),
                   DoubleToString(t.entry, _Digits), DoubleToString(t.sl, _Digits), DoubleToString(t.tp, _Digits),
                   rr, t.conf, t.model, result, r, CsvSafe(t.reason)));
   FileClose(fh);
  }

void ShadowRemove(int i)
  {
   int n = ArraySize(g_sh);
   for(int k = i; k < n - 1; k++)
      g_sh[k] = g_sh[k + 1];
   ArrayResize(g_sh, n - 1);
  }

// follow paper trades with the last closed bar (a bar touching both SL and TP counts as a loss)
void ShadowUpdate()
  {
   if(ArraySize(g_sh) == 0) return;
   double h = iHigh(_Symbol, _Period, 1), l = iLow(_Symbol, _Period, 1);
   for(int i = ArraySize(g_sh) - 1; i >= 0; i--)
     {
      bool done = false;
      string res = "";
      double r = 0;
      if(!g_sh[i].filled)
        {
         bool hit = (g_sh[i].dir > 0) ? (l <= g_sh[i].entry) : (h >= g_sh[i].entry);
         if(hit)
            g_sh[i].filled = true;
         else if(++g_sh[i].waited >= InpShadowExpiryBars)
           {
            done = true;
            res = "EXPIRED";
           }
        }
      if(g_sh[i].filled && !done)
        {
         bool slHit = (g_sh[i].dir > 0) ? (l <= g_sh[i].sl) : (h >= g_sh[i].sl);
         bool tpHit = (g_sh[i].dir > 0) ? (h >= g_sh[i].tp) : (l <= g_sh[i].tp);
         if(slHit)      { done = true; res = "LOSS"; r = -1.0; }
         else if(tpHit) { done = true; res = "WIN";  r = MathAbs(g_sh[i].tp - g_sh[i].entry) / MathMax(_Point, MathAbs(g_sh[i].entry - g_sh[i].sl)); }
        }
      if(done)
        {
         ShadowLog("CLOSE", g_sh[i], res, r);
         if(res == "WIN")  GlobalVariableSet(ShadowKey("W"), ShadowStat("W") + 1);
         if(res == "LOSS") GlobalVariableSet(ShadowKey("L"), ShadowStat("L") + 1);
         if(res == "EXPIRED") GlobalVariableSet(ShadowKey("X"), ShadowStat("X") + 1);
         GlobalVariableSet(ShadowKey("R"), ShadowStat("R") + r);
         if(InpShadowNotify && res != "EXPIRED")
            Notify(StringFormat("SHADOW %s %s %s %.2fR", res, (g_sh[i].dir > 0 ? "LONG" : "SHORT"), _Symbol, r));
         ShadowRemove(i);
        }
     }
  }

string ShadowSystemPrompt()
  {
   return
      "You are an elite discretionary trader with full freedom of analysis. You receive screenshots of the chart " +
      "(the trading timeframe with the bot's fib zone drawn, and a higher timeframe) plus price data. " +
      "Decide on your own whether to open a trade now. Your decisions are paper-traded and compared, over at least a month, " +
      "with a rule-based bot, to find out whether you trade this market better than the rules.\n\n" +
      "The trader's own strategy, for reference: swing pivots of length 10; a close beyond the last swing is a break of structure (BOS); " +
      "fib on the BOS leg (1 = origin, 0 = extreme); short from the red 0.618-0.786 zone in a downtrend, long from the green zone in an uptrend, " +
      "stop beyond 1, target at 0. You may use it, combine it with any price-action or smart-money reasoning, or ignore it.\n\n" +
      "Rules for your answer:\n" +
      "- action NONE when there is no high-quality trade. Quality over quantity: only trades you would put real money on.\n" +
      "- LONG: stop < entry < target. SHORT: target < entry < stop. Use exact prices consistent with the current bid/ask.\n" +
      "- LIMIT orders wait for the entry price and expire if not filled; MARKET enters at the current price.\n" +
      "- The stop must sit at a real invalidation level; aim for reward:risk of at least 1.5.\n" +
      "- confidence 0-100; reason: one or two short sentences in Algerian Arabic (Darija).\n" +
      "Judge only from what you are given; do not invent prices or events.";
  }

string ShadowUserPrompt(const FibSetup &s, bool ok, double atr)
  {
   ENUM_TIMEFRAMES tf1 = HTF1();
   ENUM_TIMEFRAMES tf2 = NextTF(tf1);
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   string p = "";
   p += StringFormat("Symbol: %s | Timeframe: %s | Server time: %s | Bid %s Ask %s | ATR %s\n",
                     _Symbol, EnumToString(_Period), TimeToString(TimeCurrent()),
                     DoubleToString(tk.bid, _Digits), DoubleToString(tk.ask, _Digits), DoubleToString(atr, _Digits));
   p += StringFormat("Image 1: %s chart with the bot's zone. Image 2: %s chart.\n", EnumToString(_Period), EnumToString(tf1));
   if(ok)
      p += StringFormat("Rule bot view: %s trend, fib 1 %s, fib 0 %s, OTE %s-%s, rule score %d (%s)\n",
                        (s.dir > 0 ? "UP" : "DOWN"), DoubleToString(s.anchor, _Digits), DoubleToString(s.extreme, _Digits),
                        DoubleToString(FibPrice(s, InpZoneLow), _Digits), DoubleToString(FibPrice(s, InpZoneHigh), _Digits),
                        g_score, g_detail);
   else
      p += "Rule bot view: no valid zone right now\n";
   p += StringFormat("Trend %s: %d | Trend %s: %d (1 up, -1 down, 0 none)\n", EnumToString(tf1), TrendOn(tf1), EnumToString(tf2), TrendOn(tf2));
   p += StringFormat("LIMIT orders expire after %d bars of %s. Spread %d points. High-impact news next 4h: %s\n",
                     InpShadowExpiryBars, EnumToString(_Period), (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), UpcomingNews(4));
   p += StringFormat("Your paper record so far: %d wins, %d losses, %d expired, total %.2fR. Open paper trades: %d\n\n",
                     (int)ShadowStat("W"), (int)ShadowStat("L"), (int)ShadowStat("X"), ShadowStat("R"), ArraySize(g_sh));
   p += "Last 80 candles " + EnumToString(_Period) + ":\n" + RatesCsv(_Period, 80) + "\n";
   p += "Last 40 candles " + EnumToString(tf1) + ":\n" + RatesCsv(tf1, 40) + "\n";
   p += "Last 30 candles " + EnumToString(tf2) + ":\n" + RatesCsv(tf2, 30);
   return p;
  }

void ShadowRun(const FibSetup &s, bool ok, double atr)
  {
   if(!InpShadowEnable)
      return;
   if(IsTester() || StringLen(InpAIKey) < 20)
     {
      g_shStatus = "unavailable";
      return;
     }
   if(TimeCurrent() - g_lastShadow < InpShadowHours * 3600) return;
   if(InpShadowPrimeOnly && !InPrimeSession()) return;
   if(ArraySize(g_sh) >= InpShadowMaxOpen) return;
   string ck = DayKey("SMF_SHC_" + _Symbol + "_");
   double calls = GlobalVariableCheck(ck) ? GlobalVariableGet(ck) : 0;
   if(calls >= InpShadowMaxCallsDay)
     {
      g_shStatus = "daily limit";
      return;
     }
   GlobalVariableSet(ck, calls + 1);
   g_lastShadow = TimeCurrent();

   string schema = "{\"type\":\"object\",\"properties\":{" +
                   "\"action\":{\"type\":\"string\",\"enum\":[\"NONE\",\"LONG\",\"SHORT\"]}," +
                   "\"order_type\":{\"type\":\"string\",\"enum\":[\"LIMIT\",\"MARKET\"]}," +
                   "\"entry\":{\"type\":\"number\"}," +
                   "\"stop\":{\"type\":\"number\"}," +
                   "\"target\":{\"type\":\"number\"}," +
                   "\"confidence\":{\"type\":\"integer\"}," +
                   "\"reason\":{\"type\":\"string\"}}," +
                   "\"required\":[\"action\",\"order_type\",\"entry\",\"stop\",\"target\",\"confidence\",\"reason\"]," +
                   "\"additionalProperties\":false}";
   string inner, served, err;
   if(!CallClaude(InpShadowModel, ShadowSystemPrompt(), ShadowUserPrompt(s, ok, atr), schema, true, inner, served, err))
     {
      g_shStatus = err;
      return;
     }

   ShadowTrade t;
   string action = JsonGetString(inner, "action");
   string otype  = JsonGetString(inner, "order_type");
   t.dir     = (action == "LONG") ? 1 : (action == "SHORT" ? -1 : 0);
   t.entry   = JsonReadNumber(inner, JsonValuePos(inner, "entry", 0));
   t.sl      = JsonReadNumber(inner, JsonValuePos(inner, "stop", 0));
   t.tp      = JsonReadNumber(inner, JsonValuePos(inner, "target", 0));
   t.conf    = (int)JsonReadNumber(inner, JsonValuePos(inner, "confidence", 0));
   t.reason  = JsonGetString(inner, "reason");
   t.model   = (served != "") ? served : InpShadowModel;
   t.created = TimeCurrent();
   t.waited  = 0;
   t.filled  = false;

   if(t.dir == 0)
     {
      g_shStatus = "NONE: " + t.reason;
      ShadowLog("NONE", t, "", 0);
      return;
     }
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double cur = (t.dir > 0) ? tk.ask : tk.bid;
   // a limit already at/through the current price, or a market order, fills now at the current price
   if(otype == "MARKET" || (t.entry - cur) * t.dir >= 0)
     {
      t.entry  = cur;
      t.filled = true;
     }
   bool valid = (t.dir > 0) ? (t.sl < t.entry && t.entry < t.tp) : (t.tp < t.entry && t.entry < t.sl);
   if(!valid)
     {
      g_shStatus = "invalid prices from AI";
      ShadowLog("INVALID", t, "", 0);
      return;
     }
   int n = ArraySize(g_sh);
   ArrayResize(g_sh, n + 1);
   g_sh[n] = t;
   g_shStatus = StringFormat("%s %s %d%%", (t.dir > 0 ? "LONG" : "SHORT"), (t.filled ? "filled" : "limit"), t.conf);
   ShadowLog("OPEN", t, "", 0);
   if(InpShadowNotify)
      Notify(StringFormat("SHADOW %s %s @ %s SL %s TP %s (%d%%): %s", (t.dir > 0 ? "LONG" : "SHORT"), _Symbol,
                          DoubleToString(t.entry, _Digits), DoubleToString(t.sl, _Digits), DoubleToString(t.tp, _Digits),
                          t.conf, t.reason));
  }

string AISystemPrompt()
  {
   return
      "You are the risk reviewer of an automated trading bot. The trader is an experienced professional whose rule-based " +
      "strategy is profitable; their weakness is emotional execution, which the bot removes. Your job is to review ONE " +
      "setup the rules have already found and decide whether the bot takes it.\n\n" +
      "Strategy (Smart Money Fibonacci OTE): swing pivots of length 10; a close beyond the last swing is a break of structure (BOS) " +
      "that sets the trend. The fib is drawn on the BOS leg: level 1 = leg origin, level 0 = leg extreme. " +
      "In a downtrend the 0.618-0.786 zone is the red box -> SHORT; in an uptrend the green box -> LONG. " +
      "Entry at 0.618, stop beyond level 1, target at level 0 (or an extension).\n\n" +
      "What you decide:\n" +
      "- decision: TAKE or SKIP.\n" +
      "- confidence: 0-100, your probability-like confidence that this trade reaches its target before its stop.\n" +
      "- risk_multiplier: between 0.25 and 1.5. 1.0 = normal risk. Raise it only for clearly exceptional setups, lower it when context is mixed.\n" +
      "- reason: one or two short sentences in Algerian Arabic (Darija) for the trader's phone notification.\n\n" +
      "You cannot move the entry, stop or target, and the bot enforces hard risk limits whatever you answer. " +
      "The rules have a proven edge, so do not skip a setup for generic reasons; SKIP only for concrete problems you can name: " +
      "the higher timeframe pushing hard against the trade, price extended into a major higher-timeframe level, " +
      "high-impact news imminent, a disorderly or choppy leg, or a string of recent losses in the same conditions. " +
      "Judge from the data given; do not invent prices or events.";
  }

string AIUserPrompt(const FibSetup &s, double atr, double entry, double sl, double tp)
  {
   ENUM_TIMEFRAMES tf1 = HTF1();
   ENUM_TIMEFRAMES tf2 = NextTF(tf1);
   double rr = ((tp - entry) * s.dir) / MathMax(_Point, (entry - sl) * s.dir);
   string p = "";
   p += StringFormat("Symbol: %s | Timeframe: %s | Server time: %s\n", _Symbol, EnumToString(_Period), TimeToString(TimeCurrent()));
   if(InpAIUseImages)
      p += StringFormat("Images (when attached): 1 = %s chart with the zone drawn, 2 = %s chart.\n", EnumToString(_Period), EnumToString(tf1));
   p += StringFormat("Setup: %s (%s box)\n", (s.dir > 0 ? "LONG" : "SHORT"), (s.dir > 0 ? "green" : "red"));
   p += StringFormat("Fib 1 (origin): %s at %s | Fib 0 (extreme): %s at %s\n",
                     DoubleToString(s.anchor, _Digits), TimeToString(s.anchorTime),
                     DoubleToString(s.extreme, _Digits), TimeToString(s.extremeTime));
   p += StringFormat("OTE zone: %s - %s\n", DoubleToString(FibPrice(s, InpZoneLow), _Digits), DoubleToString(FibPrice(s, InpZoneHigh), _Digits));
   p += StringFormat("Planned entry %s | stop %s | target %s | RR %.2f | ATR %s\n",
                     DoubleToString(entry, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), rr,
                     DoubleToString(atr, _Digits));
   p += StringFormat("Rule score: %d/100 (%s) | consecutive BOS: %d | sweep: %s | FVG in zone: %s | displacement: %s\n",
                     g_score, g_detail, s.bosCount, (s.sweep ? "yes" : "no"), (s.fvg ? "yes" : "no"), (s.displacement ? "yes" : "no"));
   p += StringFormat("Trend %s: %d | Trend %s: %d (1 up, -1 down, 0 none)\n",
                     EnumToString(tf1), TrendOn(tf1), EnumToString(tf2), TrendOn(tf2));
   p += StringFormat("Spread: %d points | High-impact news next 4h: %s\n", (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), UpcomingNews(4));
   p += "Recent closed trades of the bot (symbol, time, profit): " + RecentResults() + "\n\n";
   p += "Last 60 candles " + EnumToString(_Period) + ":\n" + RatesCsv(_Period, 60) + "\n";
   p += "Last 30 candles " + EnumToString(tf1) + ":\n" + RatesCsv(tf1, 30);
   return p;
  }

// returns false if the AI says skip; sets g_aiMult / g_aiConf / g_aiReason
bool AIReview(const FibSetup &s, double atr, double entry, double sl, double tp)
  {
   if(!InpAIEnable || IsTester() || StringLen(InpAIKey) < 20)
     {
      g_aiStatus = InpAIEnable ? "unavailable" : "off";
      g_aiMult = 1.0; g_aiConf = 0; g_aiReason = ""; g_aiModel = "";
      return true;
     }

   string key = StringFormat("%d_%I64d_%I64d", s.dir, (long)s.anchorTime, (long)s.extremeTime);
   if(key == g_aiKey)
      return g_aiTake; // already reviewed this setup

   bool failTake = (InpAIOnFailure == AI_FAIL_RULES);
   string ck = DayKey("SMF_AIC_" + _Symbol + "_");
   double calls = GlobalVariableCheck(ck) ? GlobalVariableGet(ck) : 0;
   if(calls >= InpAIMaxCallsDay)
     {
      g_aiStatus = "daily AI limit";
      g_aiMult = 1.0; g_aiConf = 0; g_aiReason = "AI daily limit"; g_aiModel = "";
      return failTake;
     }
   GlobalVariableSet(ck, calls + 1);

   string model = (g_score >= InpHighScore) ? InpAIHighModel : InpAIModel;
   string schema = "{\"type\":\"object\",\"properties\":{" +
                   "\"decision\":{\"type\":\"string\",\"enum\":[\"TAKE\",\"SKIP\"]}," +
                   "\"confidence\":{\"type\":\"integer\"}," +
                   "\"risk_multiplier\":{\"type\":\"number\"}," +
                   "\"reason\":{\"type\":\"string\"}}," +
                   "\"required\":[\"decision\",\"confidence\",\"risk_multiplier\",\"reason\"]," +
                   "\"additionalProperties\":false}";
   string inner = "", servedBy = "", err = "";
   bool okCall = CallClaude(model, AISystemPrompt(), AIUserPrompt(s, atr, entry, sl, tp), schema, true, inner, servedBy, err);
   g_aiKey   = key;
   g_aiModel = model;
   if(!okCall)
     {
      g_aiStatus = err;
      g_aiTake = failTake; g_aiMult = 1.0; g_aiConf = 0; g_aiReason = "AI " + err;
      return g_aiTake;
     }
   if(servedBy != "") g_aiModel = servedBy;

   string decision = JsonGetString(inner, "decision");
   g_aiConf   = (int)JsonReadNumber(inner, JsonValuePos(inner, "confidence", 0));
   g_aiMult   = JsonReadNumber(inner, JsonValuePos(inner, "risk_multiplier", 0));
   g_aiReason = JsonGetString(inner, "reason");
   if(g_aiMult <= 0) g_aiMult = 1.0;
   g_aiMult = MathMax(InpAIMinMult, MathMin(InpAIMaxMult, g_aiMult));
   g_aiTake = (decision == "TAKE" && g_aiConf >= InpAIMinConfidence);
   g_aiStatus = StringFormat("%s %d%% x%.2f", (g_aiTake ? "TAKE" : "SKIP"), g_aiConf, g_aiMult);

   if(InpJournal)
     {
      int fh = FileOpen("SMF_ai.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
      if(fh != INVALID_HANDLE)
        {
         if(FileSize(fh) == 0)
            FileWriteString(fh, "time;symbol;tf;dir;score;model;decision;confidence;mult;taken;reason\r\n");
         FileSeek(fh, 0, SEEK_END);
         FileWriteString(fh, StringFormat("%s;%s;%s;%s;%d;%s;%s;%d;%.2f;%s;%s\r\n",
                         TimeToString(TimeCurrent()), _Symbol, EnumToString(_Period), (s.dir > 0 ? "LONG" : "SHORT"),
                         g_score, g_aiModel, decision, g_aiConf, g_aiMult, (g_aiTake ? "yes" : "no"), CsvSafe(g_aiReason)));
         FileClose(fh);
        }
     }
   if(!g_aiTake)
      Notify(StringFormat("AI SKIP %s %s (%d%%): %s", (s.dir > 0 ? "LONG" : "SHORT"), _Symbol, g_aiConf, g_aiReason));
   return g_aiTake;
  }

//+------------------------------------------------------------------+
//| Signal logic, once per closed bar                                |
//+------------------------------------------------------------------+
void OnNewBar()
  {
   FibSetup s;
   int trend = 0;
   bool ok   = BuildSetup(_Period, s, trend);
   double atr = GetATR();
   if(InpStructTrail)
      UpdateSwingCache();
   if(InpDrawZones)
      DrawSetup(s, ok);

   ShadowUpdate();

   ulong pend   = FindPending();
   bool  hasPos = HasPosition();

   string why = "", news = "";
   bool canTrade = ok && atr > 0;
   if(canTrade && !DirectionAllowed(s.dir))                        { canTrade = false; why = "direction off"; }
   if(canTrade && MathAbs(s.extreme - s.anchor) < InpMinLegAtr * atr) { canTrade = false; why = "leg too small"; }
   if(canTrade && !HigherTFAgrees(s.dir))                          { canTrade = false; why = "higher TF disagrees"; }
   if(canTrade && !SessionOK())                                    { canTrade = false; why = "outside session"; }
   if(canTrade && !SpreadOK())                                     { canTrade = false; why = "spread too high"; }
   if(canTrade && DailyLimitHit())                                 { canTrade = false; why = "daily loss limit"; }
   if(canTrade && InpMaxTradesPerDay > 0 && TradesToday() >= InpMaxTradesPerDay) { canTrade = false; why = "max trades today"; }
   if(canTrade && !hasPos && InpMaxOpenTotal > 0 && OpenPositionsTotal() >= InpMaxOpenTotal) { canTrade = false; why = "max open positions"; }
   if(canTrade && NewsBlocked(news))                               { canTrade = false; why = "news: " + news; }

   g_score = 0; g_detail = ""; g_risk = 0;
   if(ok && atr > 0)
     {
      g_score = ConfidenceScore(s, atr, g_detail);
      g_risk  = RiskForScore(g_score);
     }
   if(canTrade && g_score < InpMinScore) { canTrade = false; why = "score too low"; }

   ShadowRun(s, ok, atr);

   ShowStatus(s, ok, trend, hasPos, canTrade, why);

   if(!MarketOpenNow())
      return; // orders cannot be placed or removed while the market is closed

   if(hasPos || !canTrade)
     {
      DeletePending(pend);
      return;
     }

   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double entryPlan;
   if(InpEntryMode == ENTRY_LIMIT)
     {
      if(s.touched || s.lastBarTouch)
        {
         DeletePending(pend); // zone already traded / missed
         return;
        }
      entryPlan = FibPrice(s, InpEntryLevel);
     }
   else
     {
      DeletePending(pend);
      pend = 0;
      if(s.touched || !s.lastBarTouch)
         return;
      // rejection: candle closes in trend direction and has not closed beyond the far edge of the zone
      double zoneFar = FibPrice(s, MathMax(InpZoneLow, InpZoneHigh));
      bool rejection = (s.dir < 0) ? (s.lastClose < s.lastOpen && s.lastClose < zoneFar)
                                   : (s.lastClose > s.lastOpen && s.lastClose > zoneFar);
      if(!rejection)
         return;
      entryPlan = (s.dir > 0) ? tk.ask : tk.bid;
     }
   double slPlan = FibPrice(s, 1.0) - s.dir * atr * InpSLAtrBuffer;
   double tpPlan = FibPrice(s, InpTPLevel);

   //--- optional AI review (never above the hard limits)
   if(!AIReview(s, atr, entryPlan, slPlan, tpPlan))
     {
      ShowStatus(s, ok, trend, hasPos, false, "AI skip");
      DeletePending(pend);
      return;
     }
   g_risk = MathMin(g_risk * g_aiMult, InpMaxRiskPct);

   //--- portfolio risk cap
   if(InpMaxTotalRiskPct > 0)
     {
      double room = InpMaxTotalRiskPct - OpenRiskPct(pend);
      if(room < 0.05)
        {
         ShowStatus(s, ok, trend, hasPos, false, "portfolio risk full");
         DeletePending(pend);
         return;
        }
      g_risk = MathMin(g_risk, room);
     }
   ShowStatus(s, ok, trend, hasPos, true, "");

   if(InpEntryMode == ENTRY_LIMIT)
      PlaceLimit(s, atr, pend);
   else
      EnterMarket(s, atr);
  }

//+------------------------------------------------------------------+
//| Position management (every tick)                                 |
//| Never closes a winner early: only BE / optional partial / trail   |
//+------------------------------------------------------------------+
void ManagePositions()
  {
   double atr  = (InpTrailAtr > 0 || InpStructTrail) ? GetATR() : 0;
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      long   id   = PositionGetInteger(POSITION_IDENTIFIER);
      int    dir  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      double tp   = PositionGetDouble(POSITION_TP);
      double vol  = PositionGetDouble(POSITION_VOLUME);
      string sid  = IntegerToString(id);

      // initial risk is remembered the first time we see the position
      string rk = "SMF_R_" + sid;
      double risk;
      if(GlobalVariableCheck(rk))
         risk = GlobalVariableGet(rk);
      else
        {
         if(sl <= 0 || (sl - open) * dir >= 0) continue;
         risk = MathAbs(open - sl);
         GlobalVariableSet(rk, risk);
        }
      if(risk <= 0) continue;

      double px = (dir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double r  = (px - open) * dir / risk;

      // partial close
      string pk = "SMF_P_" + sid;
      if(InpPartialR > 0 && r >= InpPartialR && !GlobalVariableCheck(pk))
        {
         double cv = NormVolDown(vol * InpPartialPct / 100.0);
         if(cv >= vmin && vol - cv >= vmin)
           {
            if(trade.PositionClosePartial(tk, cv))
              {
               GlobalVariableSet(pk, 1);
               Notify(StringFormat("Partial close %s %.2f lots at %.1fR", _Symbol, cv, r));
              }
           }
         else
            GlobalVariableSet(pk, 1);
        }

      // runner target after the partial close
      double newTP = tp;
      if(InpPartialR > 0 && InpRunnerTPLevel < InpTPLevel && GlobalVariableCheck(pk) &&
         GlobalVariableCheck("SMF_A_" + sid) && GlobalVariableCheck("SMF_E_" + sid))
        {
         double a = GlobalVariableGet("SMF_A_" + sid), e = GlobalVariableGet("SMF_E_" + sid);
         double runner = NormPrice(e + (a - e) * InpRunnerTPLevel);
         if(tp <= 0 || (runner - tp) * dir > 0)
            newTP = runner;
        }

      double newSL = sl;
      // break-even
      if(InpBreakEvenR > 0 && r >= InpBreakEvenR)
        {
         double be = open + dir * risk * InpBEOffsetR;
         if(newSL <= 0 || (be - newSL) * dir > 0)
            newSL = be;
        }
      // ATR trailing
      if(InpTrailAtr > 0 && atr > 0 && r >= InpTrailStartR)
        {
         double tr = px - dir * atr * InpTrailAtr;
         if(newSL <= 0 || (tr - newSL) * dir > 0)
            newSL = tr;
        }
      // structure trailing: behind the latest confirmed swing
      if(InpStructTrail && r >= InpTrailStartR)
        {
         double sw = (dir > 0) ? g_swingLow : g_swingHigh;
         if(sw > 0)
           {
            double cand = sw - dir * atr * InpSLAtrBuffer;
            if((px - cand) * dir > 0 && (newSL <= 0 || (cand - newSL) * dir > 0))
               newSL = cand;
           }
        }
      newSL = NormPrice(newSL);
      bool slChanged = (newSL > 0 && MathAbs(newSL - sl) >= _Point && (px - newSL) * dir > StopDistance());
      bool tpChanged = (newTP > 0 && MathAbs(newTP - tp) >= _Point && (newTP - px) * dir > StopDistance());
      if(slChanged || tpChanged)
        {
         if(!trade.PositionModify(tk, slChanged ? newSL : sl, tpChanged ? newTP : tp))
            PrintFormat("SMF: modify failed: %s", trade.ResultRetcodeDescription());
        }
     }
  }

//+------------------------------------------------------------------+
//| Journal + notifications of opened / closed deals                 |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;

   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   long type  = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   string e = (entry == DEAL_ENTRY_IN) ? "IN" : (entry == DEAL_ENTRY_OUT ? "OUT" : "INOUT");
   string d = (type == DEAL_TYPE_BUY) ? "BUY" : (type == DEAL_TYPE_SELL ? "SELL" : "OTHER");
   double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP) +
                   HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   string reason = EnumToString((ENUM_DEAL_REASON)HistoryDealGetInteger(trans.deal, DEAL_REASON));

   if(entry == DEAL_ENTRY_IN)
      Notify(StringFormat("Filled %s %s %.2f lots @ %s", d, _Symbol, HistoryDealGetDouble(trans.deal, DEAL_VOLUME),
                          DoubleToString(HistoryDealGetDouble(trans.deal, DEAL_PRICE), _Digits)));
   else if(entry == DEAL_ENTRY_OUT)
      Notify(StringFormat("Closed %s %.2f lots: %+.2f %s (%s)", _Symbol, HistoryDealGetDouble(trans.deal, DEAL_VOLUME),
                          profit, AccountInfoString(ACCOUNT_CURRENCY), reason));

   if(!InpJournal) return;
   int fh = FileOpen("SMF_trades.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(fh == INVALID_HANDLE) return;
   if(FileSize(fh) == 0)
      FileWriteString(fh, "time;symbol;tf;entry;type;volume;price;profit;swap;commission;reason;position\r\n");
   FileSeek(fh, 0, SEEK_END);
   FileWriteString(fh, StringFormat("%s;%s;%s;%s;%s;%.2f;%s;%.2f;%.2f;%.2f;%s;%I64d\r\n",
                   TimeToString((datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME), TIME_DATE | TIME_SECONDS),
                   _Symbol, EnumToString(_Period), e, d,
                   HistoryDealGetDouble(trans.deal, DEAL_VOLUME),
                   DoubleToString(HistoryDealGetDouble(trans.deal, DEAL_PRICE), _Digits),
                   HistoryDealGetDouble(trans.deal, DEAL_PROFIT),
                   HistoryDealGetDouble(trans.deal, DEAL_SWAP),
                   HistoryDealGetDouble(trans.deal, DEAL_COMMISSION),
                   reason,
                   HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID)));
   FileClose(fh);
  }

//+------------------------------------------------------------------+
//| Chart drawing / status                                           |
//+------------------------------------------------------------------+
void DrawLevel(string name, datetime t1, double p, datetime t2, color col, string text)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_TREND, 0, t1, p, t2, p);
   else
     {
      ObjectMove(0, name, 0, t1, p);
      ObjectMove(0, name, 1, t2, p);
     }
   ObjectSetInteger(0, name, OBJPROP_COLOR, col);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void DrawSetup(const FibSetup &s, bool ok)
  {
   string zn = objPrefix + "zone", l1 = objPrefix + "fib1", l0 = objPrefix + "fib0", le = objPrefix + "entry";
   if(!ok)
     {
      ObjectDelete(0, zn); ObjectDelete(0, l1); ObjectDelete(0, l0); ObjectDelete(0, le);
      return;
     }
   datetime t2 = TimeCurrent() + PeriodSeconds(_Period) * 30;
   double a = FibPrice(s, InpZoneLow), b = FibPrice(s, InpZoneHigh);
   color col = (s.dir < 0) ? clrFireBrick : clrSeaGreen;
   if(ObjectFind(0, zn) < 0)
      ObjectCreate(0, zn, OBJ_RECTANGLE, 0, s.anchorTime, a, t2, b);
   else
     {
      ObjectMove(0, zn, 0, s.anchorTime, a);
      ObjectMove(0, zn, 1, t2, b);
     }
   ObjectSetInteger(0, zn, OBJPROP_COLOR, col);
   ObjectSetInteger(0, zn, OBJPROP_FILL, true);
   ObjectSetInteger(0, zn, OBJPROP_BACK, true);
   ObjectSetInteger(0, zn, OBJPROP_SELECTABLE, false);

   DrawLevel(l1, s.anchorTime, FibPrice(s, 1.0), t2, clrSilver, "fib 1");
   DrawLevel(l0, s.anchorTime, FibPrice(s, 0.0), t2, clrSilver, "fib 0");
   DrawLevel(le, s.anchorTime, FibPrice(s, InpEntryLevel), t2, clrGold, "entry");
  }

void ShowStatus(const FibSetup &s, bool ok, int trend, bool hasPos, bool canTrade, string why)
  {
   string tr = (trend > 0) ? "UP (green box -> LONG)" : (trend < 0 ? "DOWN (red box -> SHORT)" : "none");
   string txt = "Smart Money Fib EA v2  |  " + _Symbol + " " + EnumToString(_Period) + "\n";
   txt += "Trend: " + tr + "\n";
   if(ok)
     {
      txt += StringFormat("Zone %.3f-%.3f: %s - %s\nFib1 %s  Fib0 %s\n",
                          InpZoneLow, InpZoneHigh,
                          DoubleToString(FibPrice(s, InpZoneLow), _Digits), DoubleToString(FibPrice(s, InpZoneHigh), _Digits),
                          DoubleToString(s.anchor, _Digits), DoubleToString(s.extreme, _Digits));
      txt += StringFormat("Score: %d/100 (%s)  ->  risk %.2f%%\n", g_score, g_detail, g_risk);
     }
   else
      txt += "No valid zone\n";
   txt += "AI: " + g_aiStatus;
   if(g_aiReason != "")
      txt += "  -  " + g_aiReason;
   if(InpShadowEnable)
      txt += StringFormat("\nShadow AI: %s | W %d L %d X %d | %.2fR | open %d", g_shStatus,
                          (int)ShadowStat("W"), (int)ShadowStat("L"), (int)ShadowStat("X"), ShadowStat("R"), ArraySize(g_sh));
   txt += "\nPosition: " + (hasPos ? "open" : "none");
   if(!canTrade && why != "")
      txt += "  |  paused: " + why;
   Comment(txt);
  }
//+------------------------------------------------------------------+
