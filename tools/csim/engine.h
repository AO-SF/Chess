// engine.h - the engine of the parent directory in C, searching exactly the same tree (same node counts, scores,
// PVs and RAM figures: tests/csim.py compares them), but around a hundred times faster than the emulator. It is
// for trying and tuning ideas over many games (see main.c); the assembly stays the real engine.
//
// The names follow the assembly's, and so does the code's order wherever it could matter: moves are generated in the
// same order (gen.s), pieces keep the same list order after captures, keys are the same 16 bit ones (so that they clash
// alike), and sp follows the VM's stack pointer, since a search near the RAM limit stops going deeper.
//
// Time: cnt[] counts each kind of work done, and costs[] (fitted by fitcost.py to the emulator's board clock) turns
// the counts into the milliseconds the board would have taken.
#ifndef ENGINE_H
#define ENGINE_H
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <immintrin.h>

typedef uint16_t Move;
#define INLINE static inline __attribute__((always_inline))

// piece codes (core.s): type in bits 0-2, 8+16 black, 32 white
enum { B=1, R=2, Q=3, P=4, N=5, K=6, White=32, Black=24, Empty=64 };
enum { FlagDouble=0x0008, FlagEp=0x0088, FlagCastle=0x8008, FlagPromo=0x0808 };
enum { Inf=32000, Mate=30000, MateNear=29800, MaxPly=40, PvPlies=8, KillerPlies=16, HistMax=32, HashSide=23387 };
enum { NodeMsMax=100 }; // more board time than any node takes (they average ~14 ms)
enum { StackBase=0x82CB }; // lineBuf's address, where the search's stack starts (build.sh --verbose shows it)

// the kinds of work counted for the cost model
#define COUNTERS(X) X(Const) X(Iter) X(RootMove) X(Node) X(QNode) X(QGen) X(Eval) X(Bare) X(Quiet) X(Capture) X(HashOn) X(Special) \
	X(Struct) X(Attack) X(AttackStep) X(GenCaps) X(GenQuiets) X(Leaper) X(Pawn) X(Ray) X(RayStep) X(CapMove) X(QuietMove) \
	X(Pick) X(PickStep) X(KillerStep) X(Null) X(LeafRep) X(RepTest) X(RepStep) X(Delta) X(Guard) X(Research) X(Recount) X(PvUpdate) \
	X(RazorTest) X(LmpTest) X(NearTest) X(MateProbe) X(MateStep) X(CapGuard) X(SortStep) X(MaybeCheck) X(RookMove) X(BishopCap) X(HistTest) X(HistGain) X(HistCheck) X(HistRay) X(HistUpd) X(Extra)
enum {
#define X(n) C##n,
	COUNTERS(X)
#undef X
	CMax };

// what can be varied: the evaluation's values and the search's constants (defaults: the assembly's)
#define PARAMS(X) \
	X(rfpMargin,27) X(rfpDepth,3) X(futMargin,268) X(futDepth,1) X(deltaRank,280) X(deltaMargin,0) X(standMargin,1400) \
	X(nullPhase,3) X(nullDepth,2) X(nullR,2) X(nullDeep,4) \
	X(hist,1) X(histGood,77) X(histPawn,42) X(histMargin,18) X(histQuick,-17) X(histSlow,40) X(histTime,5000) X(histInit,38) X(histPhase,12) X(histMin,0) X(setCost,100) X(queenRoot,1) \
	X(guardSee,1) X(horizonExt,1) \
	X(timeDiv,25) X(timeInc,187) X(timeSoft,40) X(timeHard,450) X(ramLimit,1500) \
	/* ideas being tried, not in the assembly (off by default) */ \
	X(lmpDepth,0) X(lmpBase,4) X(lmpMul,4) X(razorDepth,0) X(razorMargin,300) X(razorBase,0) X(razorVerify,1) \
	X(nearLmr,0) X(nearLmp,0) X(mateProbe,0) X(chkExt,0) X(horizonMate,0) X(lmrDepth,99) X(lmrFrom,4) X(lmrFrom2,10) X(capRed,0) X(quietSort,0) \
	X(singleReply,0) X(dropMargin,0) X(dropTime,200) X(aspire,0) \
	X(xStruct,0) X(xRook,0) X(xCap,0) /* us extra for the trial terms: a structure update, a rook move, a capture */
typedef struct {
#define X(n,d) int n;
	PARAMS(X)
#undef X
	int sets, tempo;
	int32_t pst[32][16][128]; // [table set*2+mirrored][piece&15][square], packed mg<<16+eg, black's negated
	uint8_t zone[128];        // by the enemy king's square, seen from the attacker: zone*2+mirrored
	uint8_t setMap[32];       // the set of tables by enemy king's zone*8+own king's zone*2+(the enemy has a queen)
	int mapped;               // setMap is used (else the set is the enemy king's zone)
	int phase[16], kingopen, shield, passed[8], doubled, isolated, connected, bishoppair, rookopen, rooksemi, trial; // (packed; passed by rank, 1-6)
} Params;

typedef struct { int32_t score, strct; uint16_t key; uint8_t castle, phase, ep, zw, zb; } State;
typedef struct { State st; uint8_t cap, capIdx; } Undo;

typedef struct Frame { struct Frame *up; int stage, incheck, eval, legal; uint16_t key; Move pv; } Frame;

typedef struct {
	const Params *p; const uint32_t *costs;
	uint8_t mem[256], *b;  // the board, with off-board zeros around it (and in the 0x88 holes)
	uint8_t idx[128];      // each piece's place in its list
	uint8_t list[2][17], count[2]; // [0] white, [1] black; the king first
	uint64_t bb[16], occ[2]; // the same as bitboards (a1 = bit 0): by piece&15, and by side (white, black)
	int stm;
	State s;
	uint16_t hist[HistMax]; int histCount, histIrrev; // (histIrrev: the last move was a capture or a pawn move)
	// search
	uint32_t timeNode; // no need to look at the clock before this many nodes
	Move mkMove; int mkPiece; // the last move made, for maybeInCheck
	int ply, stop, tick, followPv, hashOff, ramMax, ramLimit, depthLimit;
	uint32_t nodes, nodeLimit; int timeLimit, softLimit;
	Move killers[KillerPlies][2], pv[PvPlies+1][PvPlies+1];
	Move rootBest; int rootScore, rootDepth;
	int verbose; uint8_t rootQueen[2]; // each side has a queen in the position set up
	uint8_t histTo[2][128]; // how good quiet moves to each square have been lately
	uint32_t cnt[CMax];
} Engine;

static uint16_t keyTable[16][128];
static uint8_t castleMask[128], rankOf[65], mopCentre[128], kbn[128], popT[256], freeT[256], spanT[8];
static uint32_t costsDefault[CMax]; // 1/64 us each

// Sliders by table (pext): the attacks and, for the cost model, the number of steps the assembly takes to walk the four rays
// (steps[] is as if the last square of each ray, ends, were occupied: one more for each reached that isn't)
typedef struct { uint64_t mask, ends; const uint64_t *att; const uint8_t *steps; } Slider;
static Slider sliderT[2][64]; // [0] diagonal, [1] files and ranks
static uint64_t diagRay[64][4]; // the squares on each diagonal ray, in RayD's order
static uint64_t knightBB[64], kingBB[64], pawnFrom[2][64]; // pawnFrom: squares side c's pawns attack this one from
#define COUNT(k,n) (e->cnt[C##k]+=(n))

INLINE int pack(int mg, int eg) { return mg*65536+eg; }
INLINE int egOf(int32_t s) { return (int16_t)s; }
INLINE int mgOf(int32_t s) { return (s+0x8000)>>16; }
INLINE int s64(int s) { return (s+(s&7))>>1; } // 0x88 square to 0-63
INLINE uint64_t bit(int s) { return 1ull<<s64(s); }
INLINE int cheb(int a, int b) { int f=abs((a&7)-(b&7)), r=abs((a>>4)-(b>>4)); return f>r?f:r; }

static uint64_t slide(int s, uint64_t occ, int orth, int *steps) {
	static const int D[2][4][2]={{{1,1},{1,-1},{-1,1},{-1,-1}},{{1,0},{-1,0},{0,1},{0,-1}}}; uint64_t a=0; *steps=0;
	for (int i=0;i<4;++i) for (int r=s/8,f=s%8;;) {
		r+=D[orth][i][0]; f+=D[orth][i][1]; ++*steps;
		if (r<0 || r>7 || f<0 || f>7) break;
		a|=1ull<<(r*8+f); if (occ>>(r*8+f)&1) break;
	}
	return a;
}
static void initSliders(void) {
	int n;
	for (int o=0;o<2;++o) for (int s=0;s<64;++s) {
		uint64_t m=0, edge=0; // the squares that matter: the last of each ray doesn't
		uint64_t all=slide(s,0,o,&n);
		for (int q=0;q<64;++q) if (all>>q&1) { int r=q/8, f=q%8; if (((r==0||r==7) && r!=s/8) || ((f==0||f==7) && f!=s%8)) edge|=1ull<<q; }
		m=all&~edge;
		int k=__builtin_popcountll(m); uint64_t *a=malloc(sizeof *a<<k); uint8_t *t=malloc(1<<k);
		for (int i=0;i<1<<k;++i) { a[i]=slide(s,_pdep_u64(i,m)|edge,o,&n); t[i]=n; }
		sliderT[o][s]=(Slider){m,edge,a,t};
	}
	for (int s=0;s<64;++s) for (int q=0;q<64;++q) {
		int r=q/8-s/8, f=abs(q%8-s%8), a=abs(r);
		if ((a==1&&f==2)||(a==2&&f==1)) knightBB[s]|=1ull<<q;
		if (q!=s && a<=1 && f<=1) kingBB[s]|=1ull<<q;
		if (r && f==a) diagRay[s][(r<0)*2+((q%8>s%8)^(r<0))]|=1ull<<q;
		if (f==1 && r==-1) pawnFrom[0][s]|=1ull<<q;
		if (f==1 && r==1) pawnFrom[1][s]|=1ull<<q;
	}
}
static void initTables(void) {
	initSliders();
	for (int p=0;p<16;++p) for (int s=0;s<128;++s) {
		uint16_t k=(p<<8)+0x8100+s; // (products are made unsigned, to wrap)
		k=k*40503u; k^=k>>7; k=k*40503u; k^=k>>9; keyTable[p][s]=k;
	}
	memset(castleMask,15,128);
	castleMask[0x04]=15&~3; castleMask[0x00]=15&~2; castleMask[0x07]=15&~1;
	castleMask[0x74]=15&~12; castleMask[0x70]=15&~8; castleMask[0x77]=15&~4;
	static const int rk[7]={0,3,5,9,1,3,10};
	for (int t=1;t<=6;++t) rankOf[White|t]=rankOf[Black|t]=rk[t];
	rankOf[Empty]=1;
	for (int x=0;x<256;++x) { popT[x]=__builtin_popcount(x); freeT[x]=~(x|x<<1|x>>1); }
	for (int f=0;f<8;++f) spanT[f]=(7<<f)>>1;
	for (int s=0;s<128;++s) if (!(s&0x88)) {
		int f=s&7, r=s>>4, a=3-f>f-4?3-f:f-4, c=3-r>r-4?3-r:r-4, x=f+r<14-f-r?f+r:14-f-r, y=7-f+r<7+f-r?7-f+r:7+f-r;
		mopCentre[s]=20*(a+c); kbn[s]=30*(7-x); kbn[s+8]=30*(7-y);
	}
}

// ---- making moves (make.s, board.s, struct.s, zone.s) ----

INLINE int side(int pc) { return pc&White?0:1; }
INLINE int32_t pst(const Engine *e, int pc, int sq) { return e->p->pst[pc&White?e->s.zw:e->s.zb][pc&15][sq]; }

// one side's structure; own and enemy pawns and the king as seen from white's side (black's flipped with bswap)
INLINE int32_t trialSide(const Params *p, uint64_t own, uint64_t enemy, uint64_t rooks, uint64_t bishops) { // terms not in the assembly
	const uint64_t A=0x0101010101010101ull; uint64_t x=own|own>>32, y=enemy|enemy>>32; x|=x>>16; x|=x>>8; x&=255; y|=y>>16; y|=y>>8; y&=255;
	return p->doubled*(__builtin_popcountll(own)-popT[x])+p->isolated*__builtin_popcountll(own&(x&~(x<<1|x>>1))*A)
		+p->connected*__builtin_popcountll(own&((own&~A)<<7|(own&~(A<<7))<<9))+p->bishoppair*(__builtin_popcountll(bishops)>1)
		+p->rookopen*__builtin_popcountll(rooks&(~x&~y&255)*A)+p->rooksemi*__builtin_popcountll(rooks&(~x&y&255)*A);
}
INLINE int32_t structSide(const Params *p, uint64_t own, uint64_t enemy, int k) {
	int span=spanT[k&7], x=own|own>>32, r=k>>4; int32_t s; uint64_t f, q;
	x|=x>>16; x|=x>>8;
	s=p->kingopen*popT[~x&span&255];
	if (r!=7) s+=p->shield*__builtin_popcountll((own>>8*(r+1))&(uint64_t)(span|span<<8));
	f=enemy>>8; f|=f>>8; f|=f>>16; f|=f>>32; // the squares behind enemy pawns, then those beside them
	f|=(f&~0x0101010101010101ull)>>1|(f&~0x8080808080808080ull)<<1;
	for (q=own&~f;q;q&=q-1) s+=p->passed[__builtin_ctzll(q)>>3];
	return s;
}
static int32_t structScore(const Engine *e) {
	uint64_t w=e->bb[P], b=e->bb[P+8];
	int32_t s=structSide(e->p,w,b,e->list[0][0])-structSide(e->p,__builtin_bswap64(b),__builtin_bswap64(w),e->list[1][0]^0x70);
	if (e->p->trial) s+=trialSide(e->p,w,b,e->bb[R],e->bb[B])-trialSide(e->p,__builtin_bswap64(b),__builtin_bswap64(w),__builtin_bswap64(e->bb[R+8]),__builtin_bswap64(e->bb[B+8]));
	return s;
}
static void structUpdate(Engine *e) {
	int32_t s=structScore(e);
	e->s.score+=s-e->s.strct; e->s.strct=s;
}
INLINE void toggle(Engine *e, int pc, uint64_t b) { e->bb[pc&15]^=b; e->occ[side(pc)]^=b; }

// the tables for the pieces of side c, by the kings' zones and whether the enemy has a queen
static int setFind(const Engine *e, int c) {
	const Params *p=e->p; int z[2]={p->zone[e->list[1][0]],p->zone[e->list[0][0]^0x70]};
	return p->mapped?p->setMap[(z[c]>>1)*8+(z[!c]>>1)*2+(p->queenRoot?e->rootQueen[!c]:e->bb[Q|(c?0:8)]!=0)]*2+(z[c]&1):z[c];
}
// a king has moved, or a queen has come or gone: the pieces may use other tables now
static void setsChanged(Engine *e, int c) {
	const Params *p=e->p; int old=c?e->s.zb:e->s.zw, z=setFind(e,c), n=e->count[c]; int32_t d=0;
	if (z==old) return;
	if (c) e->s.zb=z; else e->s.zw=z;
	for (int i=0;i<n;++i) { int s=e->list[c][i], pc=e->b[s]&15; d+=p->pst[z][pc][s]-p->pst[old][pc][s]; }
	e->s.score+=d; COUNT(Recount,n);
}

INLINE void listRemove(Engine *e, int sq, int c, Undo *u) {
	int i=e->idx[sq], last=--e->count[c], s=e->list[c][last];
	e->list[c][i]=s; e->idx[s]=i; e->list[c][last]=255; u->capIdx=i;
}
INLINE void listRestore(Engine *e, int sq, int c, int i) {
	int last=e->count[c]++;
	if (i!=last) { int s=e->list[c][i]; e->list[c][last]=s; e->idx[s]=last; }
	e->list[c][i]=sq; e->idx[sq]=i;
}

static void makeMove(Engine *e, Move m, Undo *u) {
	const Params *p=e->p; int from=(m>>8)&0x77, to=m&0x77, pc=e->b[from], cap=e->b[to], c=side(pc), dirty=0, t=pc&7;
	uint16_t key=0;
	u->st=e->s; u->cap=cap; e->mkMove=m; e->mkPiece=pc;
	e->s.ep=0;
	if (e->s.castle) e->s.castle&=castleMask[from]&castleMask[to];
	e->s.score+=pst(e,pc,to)-pst(e,pc,from);
	key=keyTable[pc&15][from]^keyTable[pc&15][to];
	toggle(e,pc,bit(from)|bit(to)); e->histIrrev=t==P || cap!=Empty;
	dirty=t==P || t==K;
	if (cap!=Empty) {
		COUNT(Capture,1);
		key^=keyTable[cap&15][to]; e->s.score-=pst(e,cap,to); e->s.phase-=p->phase[cap&15];
		toggle(e,cap,bit(to));
		dirty|=(cap&7)==P || (cap&7)==K;
		listRemove(e,to,!c,u);
	} else COUNT(Quiet,1);
	e->b[from]=Empty; e->b[to]=pc;
	e->list[c][e->idx[to]=e->idx[from]]=to;
	if (m&8) {
		COUNT(Special,1);
		int kind=m&0x8888;
		if (kind==FlagDouble) e->s.ep=to^16;
		else if (kind==FlagEp) {
			int s=c?to+16:to-16, v=e->b[s];
			key^=keyTable[v&15][s]; e->s.score-=pst(e,v,s); e->s.phase-=p->phase[v&15]; toggle(e,v,bit(s));
			listRemove(e,s,!c,u); e->b[s]=Empty;
		} else if (kind==FlagCastle) {
			int rf=to&4?to+1:to-2, rt=to&4?to-1:to+1, r=e->b[rf];
			key^=keyTable[r&15][rf]^keyTable[r&15][rt]; e->s.score+=pst(e,r,rt)-pst(e,r,rf);
			toggle(e,r,bit(rf)|bit(rt));
			e->b[rf]=Empty; e->b[rt]=r; e->list[c][e->idx[rt]=e->idx[rf]]=rt;
		} else {
			static const uint8_t promo[4]={Q,R,B,N};
			int n=(pc&0x38)|promo[(m>>7&1)|(m>>14&2)];
			e->b[to]=n; toggle(e,pc,bit(to)); toggle(e,n,bit(to));
			key^=keyTable[pc&15][to]^keyTable[n&15][to];
			e->s.score+=pst(e,n,to)-pst(e,pc,to); e->s.phase+=p->phase[n&15]-p->phase[pc&15];
		}
	}
	e->stm^=1;
	if (!e->hashOff) { e->s.key^=key; COUNT(HashOn,1); }
	e->s.key^=HashSide;
	if (p->trial && (dirty || t==R || cap!=Empty || (m&8))) {
		COUNT(Extra,dirty*p->xStruct+(t==R)*p->xRook+(cap!=Empty)*p->xCap); if (!dirty) structUpdate(e);
		COUNT(RookMove,(t==R)+((cap&7)==R)+(t==K && (m&8))); COUNT(BishopCap,(cap&7)==B);
	}
	if (dirty) { COUNT(Struct,1); structUpdate(e); if (t==K && !p->mapped) setsChanged(e,!c); }
	if (p->mapped && (t==K || (!p->queenRoot && ((cap&7)==Q || ((m&8) && (e->b[to]&7)==Q && t==P))))) { COUNT(Extra,p->setCost); setsChanged(e,0); setsChanged(e,1); }
}
static void unmakeMove(Engine *e, Move m, const Undo *u) {
	int from=(m>>8)&0x77, to=m&0x77, pc=e->b[to], c;
	e->stm^=1; c=e->stm;
	toggle(e,pc,bit(to));
	if ((m&8) && (m&0x0800)) pc=(pc&0x38)|P;
	e->b[from]=pc; toggle(e,pc,bit(from));
	e->list[c][e->idx[from]=e->idx[to]]=from;
	e->b[to]=u->cap;
	if (u->cap!=Empty) { toggle(e,u->cap,bit(to)); listRestore(e,to,!c,u->capIdx); }
	else if (m&8) {
		int kind=m&0x8888;
		if (kind==FlagEp) { int s=c?to+16:to-16, v=c?White|P:Black|P; e->b[s]=v; toggle(e,v,bit(s)); listRestore(e,s,!c,u->capIdx); }
		else if (kind==FlagCastle) {
			int rf=to&4?to+1:to-2, rt=to&4?to-1:to+1;
			toggle(e,e->b[rt],bit(rf)|bit(rt));
			e->b[rf]=e->b[rt]; e->b[rt]=Empty; e->list[c][e->idx[rf]=e->idx[rt]]=rf;
		}
	}
	e->s=u->st;
}

// ---- attacks and move generation (gen.s) ----

static const int8_t KnightD[8]={33,31,18,14,-14,-18,-31,-33}, KingD[8]={17,16,15,1,-1,-15,-16,-17};
static const int8_t RayD[8]={15,17,-15,-17,16,1,-1,-16}; // diagonals, then files and ranks

INLINE int sliderSteps(const Slider *t, unsigned i, uint64_t occ) { return t->steps[i]+__builtin_popcountll(t->att[i]&t->ends&~occ); }
INLINE unsigned sliderAt(const Slider *t, uint64_t occ) { return _pext_u64(occ,t->mask); }
// how many ray steps the assembly takes to find the slider attacking t (it stops there)
static __attribute__((noinline)) int attackSteps(const Engine *e, int t, int c) {
	const uint8_t *b=e->b+t; int steps=0, own=c?16:32;
	for (int i=0;i<8;++i) {
		int d=RayD[i]; const uint8_t *q=b+d; ++steps;
		while (*q==Empty) { q+=d; ++steps; }
		if ((*q&own) && !(*q&4) && (*q&(i<4?1:2))) break;
	}
	return steps;
}
// is square t attacked by side c?
INLINE int attacked(Engine *e, int t, int c) {
	int s=s64(t); const uint64_t *p=e->bb+8*c;
	COUNT(Attack,1);
	if ((pawnFrom[c][s]&p[P]) | (knightBB[s]&p[N])) return 1;
	uint64_t occ=e->occ[0]|e->occ[1]; const Slider *d=&sliderT[0][s], *o=&sliderT[1][s]; unsigned i=sliderAt(d,occ), j=sliderAt(o,occ);
	if ((d->att[i]&(p[B]|p[Q])) | (o->att[j]&(p[R]|p[Q]))) { COUNT(AttackStep,attackSteps(e,t,c)); return 1; }
	COUNT(AttackStep,sliderSteps(d,i,occ)+sliderSteps(o,j,occ));
	return (kingBB[s]&p[K])!=0;
}
INLINE int kingAttacked(Engine *e, int c) { return attacked(e,e->list[c][0],!c); }
INLINE int sideInCheck(Engine *e) { return kingAttacked(e,e->stm); }

INLINE int s88(int s) { return s+(s&56); } // 0-63 to 0x88
// The assembly goes through the piece list; here the pieces with something to capture are found first, and only they are
// gone through (in list order). For a knight, king, rook or queen's files and ranks, its order of directions is the targets'
// from the highest square down.
INLINE Move *genCapsSide(Engine *e, Move *o, const int c) {
	const uint8_t *b=e->b; const int en=c?White:16, fwd=c?-16:16; Move *start=o; int step=0;
	const uint64_t *p=e->bb+8*c, enemy=e->occ[!c], occ=enemy|e->occ[c], notA=~0x0101010101010101ull, notH=~0x8080808080808080ull;
	const uint64_t last=c?0xFF00ull:0xFF000000000000ull;
	uint64_t att[16], q; unsigned from=0; // the targets of each piece, by list index
	for (q=p[N];q;q&=q-1) { int s=__builtin_ctzll(q); uint64_t a=knightBB[s]&enemy; if (a) { int i=e->idx[s88(s)]; att[i]=a; from|=1u<<i; } }
	{ uint64_t a=kingBB[s64(e->list[c][0])]&enemy; if (a) { att[0]=a; from|=1; } }
	q=c?((enemy&notA)<<7|(enemy&notH)<<9)&p[P]:((enemy&notA)>>9|(enemy&notH)>>7)&p[P]; // pawns with a capture
	q|=p[P]&last;
	for (;q;q&=q-1) from|=1u<<e->idx[s88(__builtin_ctzll(q))];
	uint64_t diag[16], dg=p[B]|p[Q], og=p[R]|p[Q];
	for (q=dg|og;q;q&=q-1) {
		int s=__builtin_ctzll(q); uint64_t v=q&-q, x=0, y=0;
		if (dg&v) { const Slider *t=&sliderT[0][s]; unsigned j=sliderAt(t,occ); step+=sliderSteps(t,j,occ); x=t->att[j]&enemy; }
		if (og&v) { const Slider *t=&sliderT[1][s]; unsigned j=sliderAt(t,occ); step+=sliderSteps(t,j,occ); y=t->att[j]&enemy; }
		if (x|y) { int i=e->idx[s88(s)]; diag[i]=x; att[i]=y; from|=1u<<i; }
	}
	for (;from;from&=from-1) {
		int i=__builtin_ctz(from), s=e->list[c][i], pc=b[s]&7; Move f=s<<8;
		if (pc==P) {
			if (c?s<0x20:s>=0x60) {
				const int off[3]={fwd-1,fwd,fwd+1};
				for (int k=0;k<3;++k) if (b[s+off[k]]&(k==1?Empty:en)) {
					Move m=f|(s+off[k]); *o++=m|0x0808; *o++=m|0x0888; *o++=m|0x8808; *o++=m|0x8888;
				}
			} else { if (b[s+fwd-1]&en) *o++=f|(s+fwd-1); if (b[s+fwd+1]&en) *o++=f|(s+fwd+1); }
			continue;
		}
		if (!(pc&4) && diag[i]) for (int k=0;k<4;++k) { uint64_t a=diag[i]&diagRay[s64(s)][k]; if (a) *o++=f|s88(__builtin_ctzll(a)); }
		for (uint64_t a=att[i];a;) { int t=63-__builtin_clzll(a); a^=1ull<<t; *o++=f|s88(t); }
	}
	if (e->s.ep) {
		int t=e->s.ep, pc=c?Black|P:White|P, s=t-(fwd-1);
		if (b[s]==pc) *o++=(s<<8)|t|FlagEp;
		s-=2; if (b[s]==pc) *o++=(s<<8)|t|FlagEp;
	}
	COUNT(GenCaps,1); COUNT(Leaper,__builtin_popcountll(p[N])+1); COUNT(Pawn,__builtin_popcountll(p[P]));
	COUNT(Ray,4*(__builtin_popcountll(dg)+__builtin_popcountll(og))); COUNT(RayStep,step); COUNT(CapMove,o-start);
	return o;
}
INLINE Move *genQuietsSide(Engine *e, Move *o, const int c, int inCheck) {
	const uint8_t *b=e->b, *l=e->list[c]; const int fwd=c?-16:16; Move *start=o; int leap=0, pawn=0, ray=0, step=0;
	for (;*l!=255;++l) {
		int s=*l, pc=b[s]; Move f=s<<8;
		if (pc&4) {
			if (pc&1) { ++leap; for (int i=0;i<8;++i) { int t=s+KnightD[i]; if (b[t]&Empty) *o++=f|t; } }
			else if (pc&2) { ++leap; for (int i=0;i<8;++i) { int t=s+KingD[i]; if (b[t]&Empty) *o++=f|t; } }
			else {
				++pawn;
				if (c?s<0x20:s>=0x60) continue;
				if (!(b[s+fwd]&Empty)) continue;
				*o++=f|(s+fwd);
				if (c?s<0x60:s>=0x20) continue;
				if (b[s+2*fwd]&Empty) *o++=f|(s+2*fwd)|FlagDouble;
			}
		} else {
			int i=pc&1?0:4, n=pc&2?8:4; ray+=n-i;
			for (;i<n;++i) { int d=RayD[i], t=s+d; ++step; while (b[t]&Empty) { *o++=f|t; t+=d; ++step; } }
		}
	}
	if (!inCheck) {
		int h=c?0x70:0, bits=c?e->s.castle>>2:e->s.castle;
		if ((bits&1) && b[h+5]==Empty && b[h+6]==Empty && !attacked(e,h+5,!c)) *o++=((h+4)<<8)|(h+6)|FlagCastle;
		if ((bits&2) && b[h+3]==Empty && b[h+2]==Empty && b[h+1]==Empty && !attacked(e,h+3,!c)) *o++=((h+4)<<8)|(h+2)|FlagCastle;
	}
	COUNT(GenQuiets,1); COUNT(Leaper,leap); COUNT(Pawn,pawn); COUNT(Ray,ray); COUNT(RayStep,step); COUNT(QuietMove,o-start);
	return o;
}
static Move *genCaps(Engine *e, Move *o) { return e->stm?genCapsSide(e,o,1):genCapsSide(e,o,0); }
static Move *genQuiets(Engine *e, Move *o, int inCheck) { return e->stm?genQuietsSide(e,o,1,inCheck):genQuietsSide(e,o,0,inCheck); }

// ---- evaluation (eval.s, endgame.s) ----

static int kpk(int p, int k, int bare, int bareToMove) {
	int r=p>>4, f=p&7, steps=7-r; if (steps>5) steps=5;
	if (cheb(p|0x70,bare)>steps+bareToMove && !(((k^p)&7)==0 && k>p)) return r*40+400;
	if (bareToMove && cheb(p,bare)==1 && cheb(p,k)!=1) goto plain;
	if (f==0 || f==7) { if ((k&7)==(f?6:1) && (k>>4)>=6) goto win; goto plain; }
	if ((unsigned)((k&7)-f+1)>2) goto plain;
	int d=(k>>4)-r;
	if (d==2 || d==3 || (d==1 && r>=4)) goto win;
plain: ;
	int t=p+32; if (t>=128) t=p|0x70;
	return (cheb(t,bare)-cheb(t,k))*10+r*20+100;
win:
	return r*40+300;
}
// one side (the other than strong) has a bare king; score is white's
static int evaluateBare(Engine *e, int score, int strong) {
	int flip=strong?0x70:0, k=e->list[strong][0]^flip, bare=e->list[!strong][0]^flip, n=e->count[strong], ph=e->s.phase, x;
	COUNT(Bare,1);
	if (ph==0) {
		int best=0;
		for (int i=1;i<n;++i) { int v=kpk(e->list[strong][i]^flip,k,bare,e->stm!=strong); if (v>best) best=v; }
		x=best+(n-2)*150;
		return strong?-x:x;
	}
	x=0;
	if (ph==2 && n==3) {
		int s1=e->list[strong][1], s2=e->list[strong][2], t1=e->b[s1]&7, t2=e->b[s2]&7;
		if ((t1^t2)==4) { int s=(t1==1?s1:s2)^flip; x=kbn[bare+8*(((s>>4)+s)&1)]; }
	}
	x+=mopCentre[bare]+16*(14-abs((bare&7)-(k&7))-abs((bare>>4)-(k>>4)));
	return strong?score-2*x:score+2*x;
}
static int evaluate(Engine *e) {
	int mg=mgOf(e->s.score), eg=egOf(e->s.score), ph=e->s.phase, d=mg-eg, v;
	COUNT(Eval,1);
	if (ph>24) ph=24;
	if (d>2730) d=2730; else if (d<-2730) d=-2730;
	v=eg+d*ph/24;
	if (e->count[1]==1) { if (e->count[0]!=1) v=evaluateBare(e,v,0); }
	else if (e->count[0]==1) v=evaluateBare(e,v,1);
	return (e->stm?-v:v)+e->p->tempo;
}

// ---- search (search.s, order.s, pv.s, history.s) ----

static int elapsed(const Engine *e) { // ms, as the board's 16 ms clock would show
	uint64_t t=0; for (int i=0;i<CMax;++i) t+=(uint64_t)e->cnt[i]*e->costs[i];
	return (int)(t/64000)&~15;
}
static void nodeTick(Engine *e, int sp) {
	if (sp>e->ramMax) e->ramMax=sp;
	++e->nodes;
	if (--e->tick) return;
	e->tick=4;
	if (e->nodeLimit && e->nodes>=e->nodeLimit) { e->stop=1; return; }
	if (e->timeLimit && e->nodes>=e->timeNode) {
		int left=e->timeLimit-elapsed(e);
		if (left<=0) e->stop=1; else e->timeNode=e->nodes+left/NodeMsMax;
	}
}
static int repetition(Engine *e, uint16_t key, const Frame *up) {
	int p=e->ply-2;
	COUNT(RepTest,1);
	if ((e->mkPiece&7)==P || (up && up->stage!=1 && up->stage!=4)) return 0; // only where the position could be the same
	if (p>0) up=up->up->up;
	for (;;) {
		p-=2; COUNT(RepStep,1);
		if (p<=0) break;
		up=up->up; if (up->key==key) return 1;
		up=up->up;
	}
	for (int i=-p;i<e->histCount;i+=2) { COUNT(RepStep,1); if (e->hist[i]==key) return 1; }
	return 0;
}
INLINE void pickBest(Engine *e, Move *cur, Move *end) {
	int best=0; Move *at=cur; COUNT(Pick,1); COUNT(PickStep,end-cur);
	for (Move *q=cur;q<end;++q) { int k=rankOf[e->b[*q&0x77]]*16-rankOf[e->b[(*q>>8)&0x77]]; if (k>best) { best=k; at=q; } }
	Move t=*cur; *cur=*at; *at=t;
}
static Move *killerToFront(Engine *e, Move *pos, Move *end, Move k) {
	if (!k) return pos;
	for (Move *q=pos;q<end;++q) { COUNT(KillerStep,1); if (*q==k) { *q=*pos; *pos=k; return pos+1; } }
	return pos;
}
static void pvUpdate(Engine *e, Move m) {
	int p=e->ply; if (p>=PvPlies) return;
	COUNT(PvUpdate,1);
	e->pv[p][0]=m;
	for (int i=0;i<PvPlies-p-1;++i) if (!(e->pv[p][i+1]=e->pv[p+1][i])) break;
}
static int hasLegalMove(Engine *e) {
	Move l[256], *n=genCaps(e,l); n=genQuiets(e,n,1); Undo u; int c=e->stm;
	for (Move *q=l;q<n;++q) { makeMove(e,*q,&u); int bad=kingAttacked(e,c); unmakeMove(e,*q,&u); if (!bad) return 1; }
	return 0;
}
static const uint8_t *alignTable(void) {
	static uint8_t t[239]; static int done;
	if (!done) {
		for (int a=0;a<128;++a) for (int b=0;b<128;++b) if (!((a|b)&0x88) && a!=b) {
			int f=(a&7)-(b&7), r=(a>>4)-(b>>4); t[a-b+119]=!f || !r?1|4:abs(f)==abs(r)?1|8:abs(f*r)==2?2:0; }
		done=1;
	}
	return t;
}
static const uint8_t *align;
// can the move just made have given check? (cheaper than looking; as maybeInCheck in search.s)
static int maybeInCheck(Engine *e) {
	static const uint8_t mask[8]={0,8,4,12,8,2,0,0}; Move m=e->mkMove;
	COUNT(MaybeCheck,1);
	if ((m&8) && (m&0x8888)!=FlagDouble) return 1;
	int k=e->list[e->stm][0]; const uint8_t *t=align+119-k;
	return (t[m>>8&0x77]&1) || (t[m&0x77]&mask[e->mkPiece&7]);
}
static int sideInCheckFast(Engine *e) { return maybeInCheck(e) && sideInCheck(e); }

// ideas being tried: does a queen or knight move beside the enemy king mate? (mode 2: any queen or rook check too)
static int mateProbe(Engine *e, int mode) {
	int c=e->stm, k=e->list[!c][0], own=c?16:32; Move l[64]; int n=0;
	const uint8_t *b=e->b;
	COUNT(MateProbe,1);
	for (int i=1;i<e->count[c];++i) {
		int s=e->list[c][i], t=b[s]&7;
		if (t==N) {
			if (cheb(s,k)>4) continue;
			for (int j=0;j<8;++j) { int q=s+KnightD[j]; COUNT(MateStep,1); if (!(q&0x88) && !(b[q]&own))
				for (int x=0;x<8;++x) if (q+KnightD[x]==k) l[n++]=(s<<8)|q; }
		} else if (t==Q || (mode>1 && t==R)) {
			for (int j=t==R?4:0;j<8;++j) for (int q=s+RayD[j];b[q]&112;q+=RayD[j]) {
				COUNT(MateStep,1);
				if (b[q]&own) break;
				if (t==Q && cheb(q,k)==1) { if (n<60) l[n++]=(s<<8)|q; }
				else if (mode>1 && align[q-k+119]) {
					int f=(q&7)-(k&7), r=(q>>4)-(k>>4), d=(f<0)-(f>0)+16*((r<0)-(r>0)), y=q+d;
					if (!(t==R && f && r)) { while (y!=k && b[y]==Empty) y+=d; if (y==k && n<60) l[n++]=(s<<8)|q; }
				}
				if (!(b[q]&Empty)) break;
			}
		}
	}
	int h=e->hashOff, found=0; e->hashOff=1;
	for (int i=0;i<n && !found;++i) {
		Undo u; int to=l[i]&0x77;
		// a queen beside the king must be guarded (an attack test, less the queen itself, before trying the move)
		if ((b[l[i]>>8]&7)==Q && cheb(to,k)==1) {
			uint8_t q=b[l[i]>>8]; e->b[l[i]>>8]=Empty; int g=attacked(e,to,c); e->b[l[i]>>8]=q; if (!g) continue; }
		makeMove(e,l[i],&u);
		if (!kingAttacked(e,c) && sideInCheck(e) && !hasLegalMove(e)) found=1;
		unmakeMove(e,l[i],&u);
	}
	e->hashOff=h;
	return found;
}

// the history rule: is this quiet move (when not in check) to be skipped?
static int histSkip(Engine *e, Move m, int eval, int alpha, int depth) {
	static const uint8_t mask[8]={0,8,4,12,8,2,0,0}; const Params *p=e->p; const uint8_t *b=e->b;
	int from=m>>8&0x77, to=m&0x77, c=e->stm, pc=b[from], t=pc&7; COUNT(HistTest,1);
	if (e->histTo[c][to]>=p->histGood) return 0;
	COUNT(HistGain,1);
	int32_t d=pst(e,pc,to)-pst(e,pc,from); int g=e->s.phase>=p->histPhase?mgOf(d):egOf(d); if (c) g=-g;
	if (eval+g+(t==P?p->histPawn:0)-p->histMargin+(depth-1)*(e->timeLimit && e->softLimit<p->histTime?p->histQuick:p->histSlow)>alpha) return 0;
	COUNT(HistCheck,1);
	if ((m&8) && (m&0x8888)!=FlagDouble) return 0;
	int k=e->list[!c][0], a=align[to-k+119]&mask[t];
	if (!a) return 1;
	if (t==N) return 0;
	if (t==P) { int x=c?to-k:k-to; return x!=15 && x!=17; }
	int f=(k&7)-(to&7), q=(k>>4)-(to>>4), s=(f>0)-(f<0)+16*((q>0)-(q<0));
	for (int z=to+s;;z+=s) { COUNT(HistRay,1); if (z==k) return 0; if (b[z]!=Empty) return 1; }
}

// a node: depth>0 full width, otherwise quiescence. sp: the VM's stack pointer on entry
static int search(Engine *e, int alpha, int beta, int depth, int sp, Frame *up) {
	const Params *p=e->p; Frame f; Move l[256], *cur, *end; int eval, best, val;
	if (e->ply<PvPlies) e->pv[e->ply][0]=0;
	int horizon=!up || up->stage!=2, known=-1;
	if (p->horizonExt && depth<=0 && horizon && sp<e->ramLimit && e->ply<=e->rootDepth+p->horizonExt && (known=sideInCheckFast(e))) depth=1;
	if (depth<=0 || sp>=e->ramLimit) { // searchLeaf: qsearch
		if (!up || up->stage==1) { COUNT(LeafRep,1); if (repetition(e,e->s.key,up)) return 0; }
		if (horizon && p->horizonMate && (known=known<0?sideInCheck(e):known) && sp<e->ramLimit && !hasLegalMove(e)) return -Mate+e->ply;
		COUNT(QNode,1);
		nodeTick(e,sp);
		eval=evaluate(e);
		if (eval>=beta) return eval;
		if (p->mateProbe && horizon && known<=0 && sp<e->ramLimit && mateProbe(e,p->mateProbe)) return Mate-e->ply-1;
		if (eval>alpha) alpha=eval;
		if (eval+p->standMargin<=alpha || e->ply>=MaxPly || sp>=e->ramLimit) return eval;
		COUNT(QGen,1);
		f.up=up; f.key=e->s.key; f.stage=2; f.incheck=known<0?maybeInCheck(e):0; f.eval=eval; f.legal=1; f.pv=0; best=eval; depth=0;
		cur=l; end=genCaps(e,l);
	} else {
		COUNT(Node,1);
		nodeTick(e,sp);
		f.up=up; f.key=e->s.key; f.stage=0; f.legal=0; best=-Inf;
		f.incheck=known<0?sideInCheckFast(e):known;
		if (f.incheck && depth<=p->chkExt && e->ply<=e->rootDepth+2) ++depth;
		if (repetition(e,f.key,up)) return 0;
		eval=f.eval=evaluate(e);
		f.pv=0;
		if (e->followPv) { if (e->ply<PvPlies) f.pv=e->pv[0][e->ply]; if (!f.pv) e->followPv=0; }
		if (!f.incheck && beta<MateNear) {
			if (depth<=p->rfpDepth && eval-p->rfpMargin*depth>=beta) return eval-p->rfpMargin*depth;
			if (depth<=p->razorDepth && !f.pv) {
				COUNT(RazorTest,1);
				if (eval+p->razorBase+p->razorMargin*depth<=alpha) {
					e->hashOff=0; Frame q=f; q.stage=0;
					val=search(e,alpha,alpha+1,0,sp+30,&q);
					if (e->stop) return 0;
					if (val<=alpha || !p->razorVerify) return val;
				}
			}
			if (!f.pv && depth>=p->nullDepth && eval>=beta && e->s.phase>=p->nullPhase && (!up || up->stage!=3)) {
				State s=e->s; COUNT(Null,1);
				f.stage=3; e->s.ep=0; e->stm^=1; e->s.key^=HashSide; ++e->ply;
				e->mkMove=e->list[e->stm][0]*257; e->mkPiece=K;
				int d=depth-1-p->nullR; if (d>=p->nullDeep) --d;
				val=-search(e,-beta,-beta+1,d,sp+44,&f);
				--e->ply; e->stm^=1; e->s=s; f.stage=0;
				if (e->stop) return 0;
				if (val>=beta) return val<MateNear?val:beta;
			}
		}
		if (f.pv) { f.stage=4; l[0]=f.pv; cur=l; end=l+1; }
		else { cur=l; end=genCaps(e,l); }
	}
	int c=e->stm, frame=sp+26, call=p->lmrDepth<99 || p->capRed?24:22; // (a reduction is kept on the stack)
	for (;;) {
		if (cur>=end) { // searchStageEnd
			if (f.stage==4) { f.stage=0; cur=l; end=genCaps(e,l); continue; }
			if (f.stage!=0) break;
			if (!f.incheck && depth<=p->futDepth && f.eval+p->futMargin*depth<=alpha) {
				if (f.eval+p->futMargin*depth>best) best=f.eval+p->futMargin*depth;
				f.legal=1; break;
			}
			f.stage=1; cur=l; end=genQuiets(e,l,f.incheck);
			if (p->quietSort && depth>=p->quietSort) { // by piece-square gain (an insertion sort)
				int g[256]; COUNT(SortStep,2*(end-l));
				for (int i=0;i<end-l;++i) {
					Move m=l[i]; int pc=e->b[m>>8&0x77], d=pst(e,pc,m&0x77)-pst(e,pc,m>>8&0x77), v=c?-mgOf(d):mgOf(d), j=i;
					for (;j>0 && g[j-1]<v;--j) { g[j]=g[j-1]; l[j]=l[j-1]; COUNT(SortStep,1); }
					g[j]=v; l[j]=m;
				}
			}
			if (e->ply<KillerPlies) { Move *q=killerToFront(e,cur,end,e->killers[e->ply][0]); killerToFront(e,q,end,e->killers[e->ply][1]); }
			continue;
		}
		if (f.stage!=1) pickBest(e,cur,end);
		Move m=*cur++;
		if (f.pv && f.stage!=4) { e->followPv=0; if (m==f.pv) continue; }
		if (f.stage==2 && (m&FlagPromo)!=FlagPromo) {
			int to=m&0x77, v=rankOf[e->b[to]];
			COUNT(Delta,1);
			if (v*p->deltaRank+p->deltaMargin+f.eval<=alpha) break;
			if (p->guardSee && rankOf[e->b[(m>>8)&0x77]]>v) {
				int g=c?to-17:to+15, pw=c?White|P:Black|P;
				COUNT(Guard,1);
				if (!(g&0x88) && e->b[g]==pw) continue;
				if (!((g+2)&0x88) && e->b[g+2]==pw) continue;
			}
		}
		int near=0;
		if (f.stage==1 && !f.incheck && (p->nearLmr || p->nearLmp)) { COUNT(NearTest,1); near=cheb(m&0x77,e->list[!c][0]); }
		if (f.stage==1 && !f.incheck && depth<=p->lmpDepth && best>-MateNear) {
			COUNT(LmpTest,1);
			if (f.legal>=p->lmpBase+p->lmpMul*(depth-1) && !(near && near<=p->nearLmp)) { if (p->nearLmp) continue; break; }
		}
		if (p->hist && f.stage==1 && !f.incheck && e->s.phase>=p->histMin && histSkip(e,m,f.eval,alpha,depth)) { if (best<alpha) best=alpha; if (!f.legal) f.legal=1; continue; }
		int badCap=0;
		if (p->capRed && f.stage==0 && !f.incheck && depth>=p->capRed && (m&FlagPromo)!=FlagPromo && rankOf[e->b[(m>>8)&0x77]]>rankOf[e->b[m&0x77]]) {
			int g=c?(m&0x77)-17:(m&0x77)+15, pw=c?White|P:Black|P; COUNT(CapGuard,1);
			badCap=(!(g&0x88) && e->b[g]==pw) || (!((g+2)&0x88) && e->b[g+2]==pw);
		}
		Undo u; int listEnd=frame+2*(int)(end-l);
		e->hashOff=f.stage==2;
		makeMove(e,m,&u);
		// (moverInCheckFast: no test for a move that can't expose the king)
		{
			int k=e->list[c][0], from=(m>>8)&0x77;
			if ((k==(m&0x77) || ((m&8) && (m&0x8888)!=FlagDouble) || f.incheck || (align[from-k+119]&1)) && kingAttacked(e,c)) { unmakeMove(e,m,&u); continue; }
		}
		++f.legal;
		int red=0;
		if (f.stage==1 && !f.incheck && depth>=p->lmrDepth && f.legal>=p->lmrFrom) red=f.legal>=p->lmrFrom2?2:1;
		if (near && near<=p->nearLmr) red=0;
		if (badCap && f.legal>1) red=1;
		int full=f.stage==2 || f.legal<=1;
		++e->ply;
		val=-search(e,full?-beta:-alpha-1,-alpha,depth-1-red,listEnd+call,&f);
		if (val>alpha && (red || (!full && val<beta))) { COUNT(Research,1); e->mkMove=m; e->mkPiece=e->b[m&0x77]; val=-search(e,-beta,-alpha,depth-1,listEnd+call,&f); }
		--e->ply;
		unmakeMove(e,m,&u);
		if (e->stop) return 0;
		if (p->hist && f.stage==1 && !f.incheck) { uint8_t *h=&e->histTo[c][m&0x77]; COUNT(HistUpd,1); if (val>alpha) *h+=(255-*h)>>2; else *h-=*h>>4; }
		if (val<=best) continue;
		best=val;
		if (val>=beta) {
			if (f.stage==1 && e->ply<KillerPlies && e->killers[e->ply][0]!=m) { e->killers[e->ply][1]=e->killers[e->ply][0]; e->killers[e->ply][0]=m; }
			return val;
		}
		if (val>alpha) { alpha=val; pvUpdate(e,m); }
	}
	if (!f.legal) return f.incheck?-Mate+e->ply:0;
	return best;
}

// ---- the root (root.s) ----

static int legalMoves(Engine *e, Move *l) {
	Move g[256], *n; Undo u; int c=e->stm, k=0, ck=sideInCheck(e), h=e->hashOff;
	e->hashOff=1; n=genCaps(e,g); n=genQuiets(e,n,ck);
	for (Move *q=g;q<n;++q) { makeMove(e,*q,&u); if (!kingAttacked(e,c)) l[k++]=*q; unmakeMove(e,*q,&u); }
	e->hashOff=h;
	return k;
}
static void printMove(Move m) {
	printf("%c%c%c%c",'a'+((m>>8)&7),'1'+((m>>12)&7),'a'+(m&7),'1'+((m>>4)&7));
	if ((m&FlagPromo)==FlagPromo) putchar("qrbn"[(m>>7&1)|(m>>14&2)]);
}
static void reportIteration(const Engine *e) {
	int s=e->rootScore;
	printf("info depth %d score ",e->rootDepth);
	if (s>MateNear) printf("mate %d",(Mate-s+1)>>1); else if (-s>MateNear) printf("mate -%d",(Mate+s+1)>>1); else printf("cp %d",s);
	printf(" nodes %u time %d pv",e->nodes,elapsed(e));
	for (int i=0;i<PvPlies && e->pv[0][i];++i) { putchar(' '); printMove(e->pv[0][i]); }
	putchar('\n');
}
// searches with the limits in e (depthLimit, nodeLimit, timeLimit, softLimit); the move is in rootBest (0: none)
static void rootSearch(Engine *e) {
	Move l[256]; int n, c=e->stm, base=StackBase+2;
	memset(e->cnt,0,sizeof e->cnt); memset(e->killers,0,sizeof e->killers); memset(e->histTo,e->p->histInit,sizeof e->histTo);
	e->pv[0][0]=0; e->stop=0; e->ply=0; e->nodes=0; e->tick=4; e->rootBest=0; e->ramMax=base; e->rootScore=0;
	if (e->p->mapped && e->p->queenRoot) { e->rootQueen[0]=e->bb[Q]!=0; e->rootQueen[1]=e->bb[Q+8]!=0; setsChanged(e,0); setsChanged(e,1); }
	e->ramLimit=0x8000+e->p->ramLimit-200; e->rootDepth=0;
	e->timeNode=0; COUNT(Const,1);
	n=legalMoves(e,l);
	if (!n) goto done;
	e->rootBest=l[0];
	if (n==1 && e->timeLimit && e->p->singleReply) goto done;
	int soft=e->softLimit, prev=0;
	while (++e->rootDepth<=e->depthLimit) {
		int alpha=-Inf, best=-Inf, at=-1, sp=base+2*n+24;
		COUNT(Iter,1);
		for (int i=0;i<n;++i) {
			Undo u; int v;
			COUNT(RootMove,1);
			e->followPv=i==0 && e->rootDepth>1; e->hashOff=0;
			makeMove(e,l[i],&u); e->ply=1;
			if (alpha==-Inf) v=-search(e,-Inf,Inf,e->rootDepth-1,sp,NULL);
			else {
				v=-search(e,-alpha-1,-alpha,e->rootDepth-1,sp,NULL);
				if (v>alpha && !e->stop) { e->mkMove=l[i]; e->mkPiece=e->b[l[i]&0x77]; v=-search(e,-Inf,-alpha,e->rootDepth-1,sp-2,NULL); }
			}
			e->ply=0; unmakeMove(e,l[i],&u);
			if (e->stop) break;
			if (v<=best) continue;
			best=alpha=v; at=i; pvUpdate(e,l[i]);
		}
		if (at<0) break;
		e->rootScore=best; e->rootBest=l[at]; l[at]=l[0]; l[0]=e->rootBest;
		if (e->verbose) reportIteration(e);
		if (e->stop || best>MateNear || best<-MateNear) break;
		if (e->p->dropMargin && e->rootDepth>1) soft=best<prev-e->p->dropMargin?e->softLimit*e->p->dropTime/100:e->softLimit;
		prev=best;
		if (e->timeLimit && elapsed(e)>=soft) break;
	}
done:
	(void)c; e->hashOff=0;
	if (e->verbose) {
		printf("info nodes %u time %d\ninfo string ram %d\nbestmove ",e->nodes,elapsed(e),e->ramMax-0x8000);
		if (e->rootBest) printMove(e->rootBest); else printf("0000");
		putchar('\n');
	}
}
// the time limits from the clock (go.s), in ms
static void setClock(Engine *e, int time, int inc) {
	const Params *p=e->p; int half=time>>16?65535:time/2, b=time/p->timeDiv, soft, hard;
	b+=inc*p->timeInc/100; if (b>65535) b=65535;
	if (b>half) b=half;
	if (b>60000) b=60000;
	if (b==0) b=1;
	soft=b*p->timeSoft/100; hard=b*p->timeHard/100;
	if (hard>60000) hard=60000;
	if (hard>half) hard=half;
	e->softLimit=soft; e->timeLimit=hard?hard:1; e->depthLimit=40; e->nodeLimit=0;
}

// ---- setting up (fen.s, board.s) ----

static void histPush(Engine *e) {
	if (e->histIrrev) e->histCount=0;
	if (e->histCount<HistMax) ++e->histCount;
	memmove(e->hist+1,e->hist,(e->histCount-1)*2); e->hist[0]=e->s.key;
}
static void place(Engine *e, int s, int pc) { int c=side(pc); e->idx[s]=e->count[c]; e->list[c][e->count[c]++]=s; }
static void setFen(Engine *e, const Params *p, const char *fen) {
	static const char L[]=" brqpnk"; int f=0, r=7; const char *q=fen;
	int v=e->verbose; const uint32_t *co=e->costs; memset(e,0,sizeof *e); e->verbose=v; e->costs=co?co:costsDefault; e->p=p; e->b=e->mem+64;
	for (int s=0;s<128;++s) if (!(s&0x88)) e->b[s]=Empty;
	memset(e->list,255,sizeof e->list);
	for (;*q && *q!=' ';++q) {
		if (*q=='/') { --r; f=0; } else if (*q<='8') f+=*q-'0';
		else { int c=*q>='a'; const char *t=strchr(L,c?*q:*q+32); e->b[r*16+f++]=(t-L)|(c?Black:White); }
	}
	for (int k=1;k>=0;--k) for (int s=0;s<128;++s) if (e->b[s]&48) if (((e->b[s]&7)==K)==k) place(e,s,e->b[s]);
	while (*q==' ') ++q;
	e->stm=*q=='b'; if (*q) ++q;
	while (*q==' ') ++q;
	for (;*q && *q!=' ';++q) e->s.castle|=*q=='K'?1:*q=='Q'?2:*q=='k'?4:*q=='q'?8:0;
	while (*q==' ') ++q;
	if (*q>='a' && *q<='h') e->s.ep=(q[0]-'a')+16*(q[1]-'1');
	e->s.key=e->stm?HashSide:0;
	for (int s=0;s<128;++s) if (e->b[s]&48) toggle(e,e->b[s],bit(s)); // (setFind looks for queens)
	e->rootQueen[0]=e->bb[Q]!=0; e->rootQueen[1]=e->bb[Q+8]!=0; e->s.zw=setFind(e,0); e->s.zb=setFind(e,1);
	for (int s=0;s<128;++s) if (e->b[s]&48) {
		int pc=e->b[s]; e->s.score+=pst(e,pc,s); e->s.phase+=p->phase[pc&15]; e->s.key^=keyTable[pc&15][s];
	}
	e->s.strct=structScore(e); e->s.score+=e->s.strct;
	histPush(e);
}

// ---- parameters ----

static void paramsDefault(Params *p) {
	memset(p,0,sizeof *p);
#define X(n,d) p->n=d;
	PARAMS(X)
#undef X
	static const int ph[7]={0,1,2,4,0,1,0};
	for (int t=1;t<=6;++t) p->phase[t]=p->phase[t+8]=ph[t];
}
static int paramSet(Params *p, const char *name, int v) {
#define X(n,d) if (!strcmp(name,#n)) { p->n=v; return 1; }
	PARAMS(X)
#undef X
	return 0;
}
// the evaluation's values, from evalfile.py
static void evalLoad(Params *p, const char *path) {
	FILE *f=fopen(path,"r"); char w[32]; int a, b;
	if (!f) { fprintf(stderr,"can't open %s\n",path); exit(1); }
	p->mapped=0;
	while (fscanf(f,"%31s",w)==1) {
		if (!strcmp(w,"tempo")) { if (fscanf(f,"%d",&p->tempo)!=1) break; }
		else if (!strcmp(w,"zones")) { for (int i=0;i<64;++i) { if (fscanf(f,"%d %d",&a,&b)!=2) break; p->zone[i/8*16+i%8]=a*2+b; } }
		else if (!strcmp(w,"setmap")) { p->mapped=1; for (int i=0;i<32;++i) { if (fscanf(f,"%d",&a)!=1) break; p->setMap[i]=a; } }
		else if (!strcmp(w,"set")) { // set number, then for types 1-6: 64 mg eg pairs, a1..h8
			int n; if (fscanf(f,"%d",&n)!=1) break;
			for (int t=1;t<=6;++t) for (int i=0;i<64;++i) {
				if (fscanf(f,"%d %d",&a,&b)!=2) break;
				int s=i/8*16+i%8, v=pack(a,b);
				p->pst[n*2][t][s]=v; p->pst[n*2][t+8][s^0x70]=-v; p->pst[n*2+1][t][s^7]=v; p->pst[n*2+1][t+8][s^0x77]=-v;
			}
		} else { // a structure term: name mg eg
			if (fscanf(f,"%d %d",&a,&b)!=2) break;
			if (!strcmp(w,"kingopen")) p->kingopen=pack(a,b); else if (!strcmp(w,"shield")) p->shield=pack(a,b);
			else if (!strcmp(w,"doubled")) p->doubled=pack(a,b); else if (!strcmp(w,"isolated")) p->isolated=pack(a,b);
			else if (!strcmp(w,"connected")) p->connected=pack(a,b); else if (!strcmp(w,"bishoppair")) p->bishoppair=pack(a,b);
			else if (!strcmp(w,"rookopen")) p->rookopen=pack(a,b); else if (!strcmp(w,"rooksemi")) p->rooksemi=pack(a,b);
			else if (!strncmp(w,"passed",6)) p->passed[w[6]-'1']=pack(a,b); else { fprintf(stderr,"unknown term %s\n",w); exit(1); }
		}
	}
	fclose(f);
	p->trial=p->doubled || p->isolated || p->connected || p->bishoppair || p->rookopen || p->rooksemi;
}
static void costsLoad(uint32_t *costs, const char *path) {
	static const char *names[]={
#define X(n) #n,
	COUNTERS(X)
#undef X
	};
	FILE *f=fopen(path,"r"); char w[32]; double v;
	if (!f) { fprintf(stderr,"can't open %s\n",path); exit(1); }
	while (fscanf(f,"%31s %lf",w,&v)==2) for (int i=0;i<CMax;++i) if (!strcmp(w,names[i])) costs[i]=v*64+.5;
	fclose(f);
}
#endif
