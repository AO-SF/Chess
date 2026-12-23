// main.c - the C engine's commands (see engine.h)
//   csim eval=FILE [costs=FILE] [param=value...]
//     a small UCI loop (position fen, go depth/nodes/wtime.., ramLimit N), for comparing it with the assembly
//   csim match [games=N] [threads=N] [tc=BASE+INC] [seed=N] [quiet=1] book=FILE [settings of both...] A [settings...] B [settings...]
//     a match between two versions, in board time. dump=FILE writes the games' quiet positions for fit.c; rand=N plays N
//     random moves first. book: a FEN a line. settings: eval=, costs= and the parameters in engine.h
// Build: build.sh (or gcc -O3 -march=native -o csim main.c -lm -lpthread); needs BMI2 (pext)
#include "engine.h"
#include "match.h"

static void setting(Params *p, uint32_t *cost, char *a) {
	char name[32]; char *q=strchr(a,'='); size_t n=q?(size_t)(q-a):0;
	if (!strncmp(a,"eval=",5)) evalLoad(p,q+1);
	else if (!strncmp(a,"costs=",6)) costsLoad(cost,q+1);
	else {
		if (!q || n>=sizeof name) { fprintf(stderr,"what is %s?\n",a); exit(1); }
		memcpy(name,a,n); name[n]=0;
		if (!paramSet(p,name,atoi(q+1))) { fprintf(stderr,"unknown parameter %s\n",name); exit(1); }
	}
}
static int matchMain(int argc, char **argv) {
	int which=2; char *q, *book=NULL;
	M.games=1000; M.threads=1; M.tc=120000; M.inc=1000; M.seed=1;
	for (int k=0;k<2;++k) paramsDefault(&M.s[k].p);
	for (int i=2;i<argc;++i) {
		char *a=argv[i];
		if (!strcmp(a,"A")) which=0; else if (!strcmp(a,"B")) which=1;
		else if (!strncmp(a,"games=",6)) M.games=atoi(a+6); else if (!strncmp(a,"threads=",8)) M.threads=atoi(a+8);
		else if (!strncmp(a,"seed=",5)) M.seed=atoi(a+5); else if (!strncmp(a,"quiet=",6)) M.quiet=atoi(a+6);
		else if (!strncmp(a,"book=",5)) book=a+5;
		else if (!strncmp(a,"rand=",5)) M.rnd=atoi(a+5);
		else if (!strncmp(a,"dump=",5)) { if (!(M.log=fopen(a+5,"wb"))) { perror(a+5); exit(1); } }
		else if (!strncmp(a,"tc=",3)) { M.tc=atof(a+3)*1000; if ((q=strchr(a,'+'))) M.inc=atof(q+1)*1000; }
		else for (int k=0;k<2;++k) if (which==2 || which==k) setting(&M.s[k].p,M.s[k].cost,a);
	}
	if (book) bookLoad(book);
	if (!M.bookN || M.threads<1 || M.threads>64) { fprintf(stderr,"match needs book=FILE and 1-64 threads\n"); return 1; }
	int r=matchRun(); if (M.log) fclose(M.log);
	return r;
}
int main(int argc, char **argv) {
	static Params p; static Engine e; char line[4096];
	initTables(); align=alignTable(); paramsDefault(&p);
	if (argc>1 && !strcmp(argv[1],"match")) return matchMain(argc,argv);
	for (int i=1;i<argc;++i) setting(&p,costsDefault,argv[i]);
	e.verbose=1;
	int counters=getenv("COUNTERS")!=NULL;
	setFen(&e,&p,"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1");
	while (fgets(line,sizeof line,stdin)) {
		line[strcspn(line,"\r\n")]=0;
		if (!strncmp(line,"position fen ",13)) {
			char *mv=strstr(line," moves "); if (mv) { *mv=0; mv+=7; }
			setFen(&e,&p,line+13);
			for (char *t=mv?strtok(mv," "):NULL;t;t=strtok(NULL," ")) {
				Move l[256]; int n=legalMoves(&e,l), i; Undo u;
				static const char pr[]="qrbn";
				for (i=0;i<n;++i) {
					Move m=l[i]; int f=(m>>8)&0x77, o=m&0x77;
					if (t[0]=='a'+(f&7) && t[1]=='1'+(f>>4) && t[2]=='a'+(o&7) && t[3]=='1'+(o>>4) &&
						((m&FlagPromo)!=FlagPromo || t[4]==pr[(m>>7&1)|(m>>14&2)])) break;
				}
				if (i==n) { printf("info string illegal move: %s\n",t); break; }
				makeMove(&e,l[i],&u); histPush(&e);
			}
		} else if (!strncmp(line,"go",2)) {
			char *q; e.depthLimit=40; e.nodeLimit=0; e.timeLimit=e.softLimit=0;
			if ((q=strstr(line,"depth "))) e.depthLimit=atoi(q+6);
			if ((q=strstr(line,"nodes "))) e.nodeLimit=atoi(q+6);
			if ((q=strstr(line,e.stm?"btime ":"wtime "))) { int t=atoi(q+6), i=0; if ((q=strstr(line,e.stm?"binc ":"winc "))) i=atoi(q+5); setClock(&e,t,i); }
			rootSearch(&e);
			if (counters) { printf("counters"); for (int i=0;i<CMax;++i) printf(" %u",e.cnt[i]); putchar('\n'); }
			fflush(stdout);
		} else if (!strncmp(line,"ramLimit ",9)) p.ramLimit=atoi(line+9);
		else if (!strcmp(line,"quit")) break;
	}
	return 0;
}
