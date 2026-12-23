// match.h - plays two versions of the C engine against each other, in board time (engine.h's cost model)
//
// Each opening is played twice with the colours swapped, and the error bars come from the spread of the pairs' scores.
// The clock works as in tools/bridge.py's board time games: a move is charged the search's time, a flag fall is counted
// but doesn't lose the game. No opening book. The engines are deterministic, so that a repeated game would tell nothing new:
// openings are taken in a random order without repeats, and each pair's clock is varied by up to 10%, for when they run out.
#include <math.h>
#include <pthread.h>
#include <time.h>

typedef struct { Params p; uint32_t cost[CMax]; } Side;
// a position for fit.c, from white's side: the pieces (piece&15, in the order of occ's bits), the search's score, the result
typedef struct { uint64_t occ; uint8_t pc[16]; int16_t score, eval; uint8_t result, stm; uint16_t ply; } Record;
typedef struct { int games, threads, tc, inc, quiet, rnd; uint64_t seed; char **book; int bookN; Side s[2]; FILE *log; } Match;
static Match M;
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static int nextPair, donePairs; static long wdl[3], penta[5], flags[2];
static double sumMs[2], sumNodes[2], sumDepth[2]; static long moves_[2];

static uint64_t mix(uint64_t x) { x+=0x9E3779B97F4A7C15ull; x=(x^x>>30)*0xBF58476D1CE4E5B9ull; x=(x^x>>27)*0x94D049BB133111EBull; return x^x>>31; }
static uint64_t gameKey(const Engine *e) { // for the threefold rule: the position, castling rights and a usable en passant square
	uint64_t k=mix(e->stm*16+e->s.castle);
	for (int c=0;c<2;++c) for (int i=0;i<e->count[c];++i) { int s=e->list[c][i]; k+=mix(4096+(e->b[s]&15)*128+s); }
	if (e->s.ep) { int c=e->stm, t=e->s.ep, s=t-((c?-16:16)-1), pc=c?Black|P:White|P; if (e->b[s]==pc || e->b[s-2]==pc) k+=mix(9999+t); }
	return k;
}
static int tooFewPieces(const Engine *e) { // neither side can mate
	int n=e->count[0]+e->count[1];
	if (n==2) return 1;
	if (n!=3) return 0;
	int c=e->count[0]==2?0:1, t=e->b[e->list[c][1]]&7;
	return t==N || t==B;
}
static double eloOf(double s) { return s<=0?-999:s>=1?999:-400*log10(1/s-1); }
static void matchReport(FILE *f) {
	long n=0; double sum=0, sq=0;
	for (int i=0;i<5;++i) { n+=penta[i]; sum+=penta[i]*i/4.; }
	if (!n) return;
	double m=sum/n; for (int i=0;i<5;++i) sq+=penta[i]*(i/4.-m)*(i/4.-m);
	double se=sqrt(sq/n/n), lo=eloOf(m-1.96*se), hi=eloOf(m+1.96*se);
	fprintf(f,"%ld games: %+.1f +/- %.1f Elo, LOS %.1f%%, W %ld L %ld D %ld, pairs %ld %ld %ld %ld %ld, flags %ld %ld\n",2*n,eloOf(m),(hi-lo)/2,
		50*(1+erf((m-.5)/(se>0?se:1e-9)/sqrt(2))),wdl[0],wdl[2],wdl[1],penta[0],penta[1],penta[2],penta[3],penta[4],flags[0],flags[1]);
	fflush(f);
}
static int record(Engine *e, Record *r, int ply) { // after e's search; 0: not a position to learn from
	int best=e->rootBest, s=e->rootScore, v;
	if (!best || e->b[best&0x77]!=Empty || (best&8 && (best&0x8888)!=FlagDouble && (best&0x8888)!=FlagCastle)) return 0; // (not quiet)
	if (e->count[0]==1 || e->count[1]==1 || abs(s)>3000 || sideInCheck(e)) return 0;
	memset(r,0,sizeof *r); v=evaluate(e);
	int n=0; r->occ=e->occ[0]|e->occ[1];
	for (uint64_t q=r->occ;q;q&=q-1,++n) r->pc[n/2]|=(e->b[s88(__builtin_ctzll(q))]&15)<<4*(n&1);
	r->score=e->stm?-s:s; r->eval=e->stm?-v:v; r->stm=e->stm; r->ply=ply;
	return 1;
}
// plays a game, adding each side's ms, nodes, depth and moves to tot[side*4]; returns 2/1/0 = win/draw/loss for white. white: which side has it
static int playGame(Engine *e, const char *fen, int tc, int white, double *tot) {
	uint64_t keys[1200]; int n=0, half=0, clock[2]={tc,tc}, res, recs=0; Record *rec=M.log?malloc(1200*sizeof *rec):NULL;
	const char *q=fen; for (int i=0;i<4;++i) { q=strchr(q,' '); if (!q) break; ++q; } if (q) half=atoi(q);
	for (int i=0;i<2;++i) { e[i].verbose=0; setFen(&e[i],&M.s[i].p,fen); }
	for (int i=0;i<M.rnd;++i) { // random moves first (the same for both games of a pair, unless recording: the same game twice would teach nothing)
		Move l[256]; int k=legalMoves(&e[0],l); Undo u; if (!k) break;
		Move m=l[mix(tc*64ull+i+(M.log && white?32:0)+mix((uint64_t)(size_t)fen))%k];
		for (int j=0;j<2;++j) { makeMove(&e[j],m,&u); histPush(&e[j]); }
	}
	for (;;) {
		int c=e[0].stm, who=c?!white:white; Engine *x=&e[who]; Undo u;
		uint64_t k=gameKey(&e[0]); int reps=1; Move l[256]; int legal;
		for (int i=n-2;i>=0 && i>=n-half;i-=2) if (keys[i]==k) ++reps;
		keys[n++]=k;
		legal=legalMoves(&e[0],l);
		if (!legal) { res=sideInCheck(&e[0])?(c?2:0):1; break; }
		if (reps>=3 || half>=100 || tooFewPieces(&e[0]) || n>=1199) { res=1; break; }
		x->costs=M.s[who].cost;
		setClock(x,clock[who],M.inc); rootSearch(x);
		int t=elapsed(x); clock[who]-=t;
		if (clock[who]<0) { clock[who]=0; __atomic_fetch_add(&flags[who],1,__ATOMIC_RELAXED); }
		clock[who]+=M.inc;
		double *d=tot+who*4; d[0]+=t; d[1]+=x->nodes; d[2]+=x->rootDepth; d[3]+=1;
		if (rec) recs+=record(x,rec+recs,n);
		Move m=x->rootBest; int pc=x->b[(m>>8)&0x77], cap=x->b[m&0x77];
		half=(pc&7)==P || cap!=Empty?0:half+1;
		for (int i=0;i<2;++i) { makeMove(&e[i],m,&u); histPush(&e[i]); }
	}
	if (rec) {
		for (int i=0;i<recs;++i) rec[i].result=res;
		pthread_mutex_lock(&lock); fwrite(rec,sizeof *rec,recs,M.log); pthread_mutex_unlock(&lock);
		free(rec);
	}
	return res;
}
static void *worker(void *arg) {
	(void)arg; Engine *e=calloc(2,sizeof(Engine)); double tot[8]={0};
	for (;;) {
		int i=__atomic_fetch_add(&nextPair,1,__ATOMIC_RELAXED), r[2];
		if (i*2>=M.games) break;
		uint64_t x=mix(mix(M.seed)+i); int tc=M.tc*(0.9+0.2*(x%1000)/1000);
		const char *fen=M.book[i%M.bookN];
		r[0]=playGame(e,fen,tc,0,tot); r[1]=2-playGame(e,fen,tc,1,tot);
		pthread_mutex_lock(&lock);
		for (int k=0;k<2;++k) ++wdl[2-r[k]];
		++penta[r[0]+r[1]];
		if (++donePairs%(M.games/2/4>0?M.games/2/4:1)==0 && !M.quiet) matchReport(stdout);
		pthread_mutex_unlock(&lock);
	}
	pthread_mutex_lock(&lock);
	for (int k=0;k<2;++k) { sumMs[k]+=tot[k*4]; sumNodes[k]+=tot[k*4+1]; sumDepth[k]+=tot[k*4+2]; moves_[k]+=tot[k*4+3]; }
	pthread_mutex_unlock(&lock);
	free(e); return NULL;
}
static void bookLoad(const char *path) {
	FILE *f=fopen(path,"r"); char l[256]; int cap=0;
	if (!f) { fprintf(stderr,"can't open %s\n",path); exit(1); }
	while (fgets(l,sizeof l,f)) { l[strcspn(l,"\r\n")]=0; if (!*l) continue; if (M.bookN==cap) M.book=realloc(M.book,(cap=cap*2+1024)*sizeof(char*)); M.book[M.bookN++]=strdup(l); }
	fclose(f);
	for (int i=M.bookN-1;i>0;--i) { int k=mix(mix(M.seed+77)+i)%(i+1); char *t=M.book[i]; M.book[i]=M.book[k]; M.book[k]=t; }
}
static int matchRun(void) {
	pthread_t t[64]; struct timespec a, b;
	clock_gettime(CLOCK_MONOTONIC,&a);
	for (int i=0;i<M.threads;++i) pthread_create(&t[i],NULL,worker,NULL);
	for (int i=0;i<M.threads;++i) pthread_join(t[i],NULL);
	clock_gettime(CLOCK_MONOTONIC,&b);
	double s=b.tv_sec-a.tv_sec+(b.tv_nsec-a.tv_nsec)/1e9;
	if (M.quiet) matchReport(stdout);
	for (int k=0;k<2;++k) printf("%c: %.1f s, %.0f nodes, depth %.2f a move, %.1f nodes/s on the board\n",'A'+k,sumMs[k]/moves_[k]/1000,sumNodes[k]/moves_[k],sumDepth[k]/moves_[k],sumNodes[k]/sumMs[k]*1000);
	printf("%.1f s: %.1f games/s, %.2f M nodes/s\n",s,2*donePairs/s,(sumNodes[0]+sumNodes[1])/s/1e6);
	return 0;
}
