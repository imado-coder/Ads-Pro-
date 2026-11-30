//+------------------------------------------------------------------+
//|                                              SmartMoneyFibEA.mq5 |
//|   Trades the Fibonacci 0.618-0.786 retracement zone that appears |
//|   after a break of structure (red box = short, green box = long) |
//+------------------------------------------------------------------+
#property copyright "Ads-Pro"
#property version   "1.00"
#property description "Smart Money Fibonacci EA: break of structure -> wait for the 0.618-0.786 retracement -> trade with the trend."
#property description "SL beyond fib level 1, TP at fib level 0 (or an extension). Fully automatic, no emotions."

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

//--- inputs
input group "=== Strategy (match your indicator) ==="
input int             InpPivotLen      = 10;          // Swing pivot length (indicator: 10)
input double          InpZoneLow       = 0.618;       // Zone fib level A
input double          InpZoneHigh      = 0.786;       // Zone fib level B
input ENUM_ENTRY_MODE InpEntryMode     = ENTRY_LIMIT; // Entry mode
input double          InpEntryLevel    = 0.618;       // Limit entry fib level
input double          InpTPLevel       = 0.0;         // TP fib level (0 = swing extreme, -0.272 = extension)
input double          InpSLAtrBuffer   = 0.10;        // SL buffer beyond fib 1 (x ATR)
input double          InpMinRR         = 1.2;         // Minimum reward:risk
input double          InpMinLegAtr     = 2.0;         // Minimum leg size (x ATR)
input int             InpAtrPeriod     = 14;          // ATR period
input int             InpLookback      = 800;         // Bars scanned for structure
input ENUM_TRADE_DIR  InpDirection     = DIR_BOTH;    // Allowed directions
input ENUM_TIMEFRAMES InpTrendTF       = PERIOD_CURRENT; // Higher-TF trend filter (CURRENT = off)

input group "=== Confidence score (0-100) ==="
input int             InpMinScore      = 45;          // Skip setups below this score
input int             InpHighScore     = 75;          // Score treated as high confidence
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

input group "=== Trade management ==="
input double          InpBreakEvenR    = 1.0;         // Move SL to break-even at R (0 = off)
input double          InpBEOffsetR     = 0.05;        // Break-even offset (R)
input double          InpPartialR      = 0.0;         // Partial close at R (0 = off)
input double          InpPartialPct    = 50.0;        // Partial close %
input double          InpTrailAtr      = 0.0;         // ATR trailing distance (0 = off)
input double          InpTrailStartR   = 1.5;         // Start trailing at R

input group "=== Sessions (server time) ==="
input int             InpStartHour     = 0;           // Start hour
input int             InpEndHour       = 24;          // End hour
input bool            InpTradeFriday   = true;        // Trade on Friday

input group "=== General ==="
input long            InpMagic         = 20261130;    // Magic number
input bool            InpDrawZones     = true;        // Draw the zone on the chart
input bool            InpJournal       = true;        // Write CSV journal (Common\Files)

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
   double   lastOpen;
   double   lastClose;
  };

//--- globals
CTrade   trade;
int      atrHandle   = INVALID_HANDLE;
datetime lastBarTime = 0;
string   objPrefix;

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
   objPrefix = "SMF_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   lastBarTime = 0;
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, objPrefix);
   if(atrHandle != INVALID_HANDLE)
      IndicatorRelease(atrHandle);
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
   int    anchorI = -1;
   int    bosCount = 0;

   for(int j = 0; j < n; j++)
     {
      int i = j - L; // candidate pivot confirmed at bar j
      if(i >= L)
        {
         bool isH = true, isL = true;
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
         if(isH) { lastPH = h[i]; lastPHi = i; phBroken = false; }
         if(isL) { lastPL = l[i]; lastPLi = i; plBroken = false; }
        }
      if(!phBroken && c[j] > lastPH)
        {
         phBroken = true;
         bosCount = (trend == 1) ? bosCount + 1 : 1;
         trend    = 1;
         anchorI  = LowestIdx(l, lastPHi, j);
        }
      if(!plBroken && c[j] < lastPL)
        {
         plBroken = true;
         bosCount = (trend == -1) ? bosCount + 1 : 1;
         trend    = -1;
         anchorI  = HighestIdx(h, lastPLi, j);
        }
     }

   if(trend == 0 || anchorI < 0)
      return false;

   s.dir = trend;
   s.bosCount = bosCount;
   int ei;
   if(trend > 0)
     {
      s.anchor  = l[anchorI];
      ei        = HighestIdx(h, anchorI, n - 1);
      s.extreme = h[ei];
     }
   else
     {
      s.anchor  = h[anchorI];
      ei        = LowestIdx(l, anchorI, n - 1);
      s.extreme = l[ei];
     }
   s.anchorTime  = t[anchorI];
   s.extremeTime = t[ei];
   if(MathAbs(s.extreme - s.anchor) < _Point)
      return false;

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
//  higher TF #1 agrees 30 | higher TF #2 agrees 15 | strong leg (>=3 ATR) 15
//  RR >= 2 : 15 (>=1.5 : 10) | 2+ BOS same direction 15 | prime session 10
int ConfidenceScore(const FibSetup &s, double atr, string &detail)
  {
   int sc = 0;
   detail = "";
   ENUM_TIMEFRAMES tf1 = (InpTrendTF != PERIOD_CURRENT && InpTrendTF != _Period) ? InpTrendTF : NextTF(_Period);
   ENUM_TIMEFRAMES tf2 = NextTF(tf1);
   FibSetup hs;
   int ht = 0;
   BuildSetup(tf1, hs, ht);
   if(ht == s.dir) { sc += 30; detail += "HTF1 "; }
   ht = 0;
   BuildSetup(tf2, hs, ht);
   if(ht == s.dir) { sc += 15; detail += "HTF2 "; }
   if(atr > 0 && MathAbs(s.extreme - s.anchor) >= 3.0 * atr) { sc += 15; detail += "Leg "; }
   double rr = PlannedRR(s, atr);
   if(rr >= 2.0)      { sc += 15; detail += "RR2 "; }
   else if(rr >= 1.5) { sc += 10; detail += "RR1.5 "; }
   if(s.bosCount >= 2) { sc += 15; detail += "BOSx" + IntegerToString(s.bosCount) + " "; }
   if(InPrimeSession()) { sc += 10; detail += "Session "; }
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
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   string key = StringFormat("SMF_DAY_%04d%02d%02d", dt.year, dt.mon, dt.day);
   if(!GlobalVariableCheck(key))
      GlobalVariableSet(key, AccountInfoDouble(ACCOUNT_BALANCE));
   double start = GlobalVariableGet(key);
   return AccountInfoDouble(ACCOUNT_EQUITY) <= start * (1.0 - InpMaxDailyLossPct / 100.0);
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

int    g_score  = 0;   // score of the setup being traded (set in OnNewBar)
string g_detail = "";
double g_risk   = 0;

void LogSetup(const FibSetup &s, string kind, double lots, double entry, double sl, double tp, double rr)
  {
   if(!InpJournal) return;
   string file = "SMF_setups.csv";
   int fh = FileOpen(file, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(fh == INVALID_HANDLE) return;
   if(FileSize(fh) == 0)
      FileWriteString(fh, "time;symbol;tf;kind;dir;lots;entry;sl;tp;rr;fib1;fib0;score;risk_pct;confluence\r\n");
   FileSeek(fh, 0, SEEK_END);
   FileWriteString(fh, StringFormat("%s;%s;%s;%s;%s;%.2f;%s;%s;%s;%.2f;%s;%s;%d;%.2f;%s\r\n",
                   TimeToString(TimeCurrent()), _Symbol, EnumToString(_Period), kind,
                   (s.dir > 0 ? "LONG" : "SHORT"), lots,
                   DoubleToString(entry, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), rr,
                   DoubleToString(s.anchor, _Digits), DoubleToString(s.extreme, _Digits),
                   g_score, g_risk, g_detail));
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
   if(ok) LogSetup(s, "MARKET", lots, price, sl, tp, rr);
   else   PrintFormat("SMF: market entry failed: %s", trade.ResultRetcodeDescription());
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
   if(ok) LogSetup(s, "LIMIT", lots, entry, sl, tp, rr);
   else   PrintFormat("SMF: limit order failed: %s", trade.ResultRetcodeDescription());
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
   if(InpDrawZones)
      DrawSetup(s, ok);

   ulong pend   = FindPending();
   bool  hasPos = HasPosition();

   string why = "";
   bool canTrade = ok && atr > 0;
   if(canTrade && !DirectionAllowed(s.dir))                        { canTrade = false; why = "direction off"; }
   if(canTrade && MathAbs(s.extreme - s.anchor) < InpMinLegAtr * atr) { canTrade = false; why = "leg too small"; }
   if(canTrade && !HigherTFAgrees(s.dir))                          { canTrade = false; why = "higher TF disagrees"; }
   if(canTrade && !SessionOK())                                    { canTrade = false; why = "outside session"; }
   if(canTrade && !SpreadOK())                                     { canTrade = false; why = "spread too high"; }
   if(canTrade && DailyLimitHit())                                 { canTrade = false; why = "daily loss limit"; }
   if(canTrade && InpMaxTradesPerDay > 0 && TradesToday() >= InpMaxTradesPerDay) { canTrade = false; why = "max trades today"; }

   g_score = 0; g_detail = ""; g_risk = 0;
   if(ok && atr > 0)
     {
      g_score = ConfidenceScore(s, atr, g_detail);
      g_risk  = RiskForScore(g_score);
     }
   if(canTrade && g_score < InpMinScore) { canTrade = false; why = "score too low"; }

   ShowStatus(s, ok, trend, hasPos, canTrade, why);

   if(hasPos || !canTrade)
     {
      DeletePending(pend);
      return;
     }

   if(InpEntryMode == ENTRY_LIMIT)
     {
      if(s.touched || s.lastBarTouch)
        {
         DeletePending(pend); // zone already traded / missed
         return;
        }
      PlaceLimit(s, atr, pend);
     }
   else
     {
      DeletePending(pend);
      if(s.touched || !s.lastBarTouch)
         return;
      // rejection: candle closes in trend direction and has not closed beyond the far edge of the zone
      double zoneFar = FibPrice(s, MathMax(InpZoneLow, InpZoneHigh));
      bool rejection = (s.dir < 0) ? (s.lastClose < s.lastOpen && s.lastClose < zoneFar)
                                   : (s.lastClose > s.lastOpen && s.lastClose > zoneFar);
      if(rejection)
         EnterMarket(s, atr);
     }
  }

//+------------------------------------------------------------------+
//| Position management (every tick)                                 |
//| Never closes a winner early: only BE / optional partial / trail   |
//+------------------------------------------------------------------+
void ManagePositions()
  {
   double atr  = (InpTrailAtr > 0) ? GetATR() : 0;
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

      // initial risk is remembered the first time we see the position
      string rk = "SMF_R_" + IntegerToString(id);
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
      if(InpPartialR > 0 && r >= InpPartialR)
        {
         string pk = "SMF_P_" + IntegerToString(id);
         if(!GlobalVariableCheck(pk))
           {
            double cv = NormVolDown(vol * InpPartialPct / 100.0);
            if(cv >= vmin && vol - cv >= vmin)
              {
               if(trade.PositionClosePartial(tk, cv))
                  GlobalVariableSet(pk, 1);
              }
            else
               GlobalVariableSet(pk, 1);
           }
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
      newSL = NormPrice(newSL);
      if(newSL > 0 && MathAbs(newSL - sl) >= _Point && (px - newSL) * dir > StopDistance())
        {
         if(!trade.PositionModify(tk, newSL, tp))
            PrintFormat("SMF: modify SL failed: %s", trade.ResultRetcodeDescription());
        }
     }
  }

//+------------------------------------------------------------------+
//| Journal of closed / opened deals                                 |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(!InpJournal || trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;

   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   long type  = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   string e = (entry == DEAL_ENTRY_IN) ? "IN" : (entry == DEAL_ENTRY_OUT ? "OUT" : "INOUT");
   string d = (type == DEAL_TYPE_BUY) ? "BUY" : (type == DEAL_TYPE_SELL ? "SELL" : "OTHER");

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
                   EnumToString((ENUM_DEAL_REASON)HistoryDealGetInteger(trans.deal, DEAL_REASON)),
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
   string txt = "Smart Money Fib EA  |  " + _Symbol + " " + EnumToString(_Period) + "\n";
   txt += "Trend: " + tr + "\n";
   if(ok)
      txt += StringFormat("Zone %.3f-%.3f: %s - %s\nFib1 %s  Fib0 %s\n",
                          InpZoneLow, InpZoneHigh,
                          DoubleToString(FibPrice(s, InpZoneLow), _Digits), DoubleToString(FibPrice(s, InpZoneHigh), _Digits),
                          DoubleToString(s.anchor, _Digits), DoubleToString(s.extreme, _Digits));
   else
      txt += "No valid zone\n";
   if(ok)
      txt += StringFormat("Score: %d/100 (%s)  ->  risk %.2f%%\n", g_score, g_detail, g_risk);
   txt += "Position: " + (hasPos ? "open" : "none");
   if(!canTrade && why != "")
      txt += "  |  paused: " + why;
   Comment(txt);
  }
//+------------------------------------------------------------------+
