// fit.c - fits the evaluation to positions from the engine's own games (csim match dump=FILE), Texel style: Gauss-Newton on
// sum (sig(eval/K) - target)^2 + ridge*(w-prior)^2, target = (1-lam)*sig(score/K) + lam*result, prior = the evaluation given.
//   fit eval=BASE out=FILE data=FILE... [lam=0.5] [K=170] [ridge=1e-5] [iters=5] [threads=12] [scale=1] [minply=0] [terms=doubled,isolated,...]
//   King zones: sets=N zones=FILE (whose zones line to use) come before eval=.
// K=0 fits K itself to the results (of the search scores). Ke: the evaluation's own K, when the scores are in other units. Reads and writes evalfile.py's format; every 20th block of
// positions is held out. The output fits the assembly's tables: a byte above a base value for each piece and phase.
// Build: gcc -O3 -march=native -o fit fit.c -lm -lpthread
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { uint64_t occ; uint8_t pc[16]; int16_t score, eval; uint8_t result, stm; uint16_t ply; } Record;
enum { NX=14, MaxK=4, MaxD=2*(384*MaxK+NX)+1, MaxT=64 };
static int KS=1, F=384+NX, D=2*(384+NX)+1; // sets of tables (king zones), values a phase, values in all
static int zoneOf[64]; // by the enemy king's square, seen from the attacker: set*2+mirrored
static const char *Xname[NX]={"kingopen","shield","passed2","passed3","passed4","passed5","passed6","passed7","doubled","isolated","connected","bishoppair","rookopen","rooksemi"};
static int off[NX]={0,0,0,0,0,0,0,0,1,1,1,1,1,1}; // terms left out (terms=a,b,... adds some)
static const int Phase[7]={0,1,2,4,0,1,0}; // by piece code: B R Q P N K
static Record *R; static long N; static double w[MaxD], prior[MaxD], K=170, Ke=0, lam=.5, scale=1; static int threads=12, minply=0;
static double freq[MaxD];
typedef struct { double *A, b[MaxD], sse[2], freq[MaxD]; long n[2]; int id, grad; } Job;
static double sig(double x) { return 1/(1+exp(-x)); }
// the active features of a position, white's minus black's: idx (below F), val; returns their number, *ph the phase (0-1)
static int feats(const Record *r, int *idx, float *val, double *ph) {
	int n=0, i=0, p=0, k[2]={0,0}, z[2]; uint64_t pw[2]={0,0}, rk_[2]={0,0}, bs[2]={0,0};
	for (uint64_t q=r->occ;q;q&=q-1,++i) {
		int s=__builtin_ctzll(q), c=r->pc[i/2]>>4*(i&1)&15, t=c&7, b=c>>3;
		p+=Phase[t]; if (t==4) pw[b]|=1ull<<s; if (t==6) k[b]=s; if (t==2) rk_[b]|=1ull<<s; if (t==1) bs[b]|=1ull<<s;
		idx[n]=(t-1)*64+(b?s^56:s); val[n++]=b?-1:1;
	}
	z[0]=zoneOf[k[1]]; z[1]=zoneOf[k[0]^56];
	for (int j=0;j<n;++j) { int q=z[val[j]<0]; idx[j]=(idx[j]^(q&1?7:0))+(q>>1)*384; }
	float x[NX]={0};
	for (int b=0;b<2;++b) {
		uint64_t own=b?__builtin_bswap64(pw[1]):pw[0], en=b?__builtin_bswap64(pw[0]):pw[1], f, q; int ks=b?k[1]^56:k[0], g=b?-1:1, rk=ks>>3;
		int span=(7<<(ks&7))>>1&255; uint64_t y=own|own>>32; y|=y>>16; y|=y>>8;
		x[0]+=g*__builtin_popcount(~y&span);
		if (rk!=7) x[1]+=g*__builtin_popcountll((own>>8*(rk+1))&(uint64_t)(span|span<<8));
		f=en>>8; f|=f>>8; f|=f>>16; f|=f>>32; f|=(f&~0x0101010101010101ull)>>1|(f&~0x8080808080808080ull)<<1;
		for (q=own&~f;q;q&=q-1) x[1+(__builtin_ctzll(q)>>3)]+=g;
	}
	for (int b=0;b<2;++b) {
		const uint64_t A=0x0101010101010101ull; uint64_t own=b?__builtin_bswap64(pw[1]):pw[0], en=b?__builtin_bswap64(pw[0]):pw[1], r2=b?__builtin_bswap64(rk_[1]):rk_[0]; int g=b?-1:1;
		uint64_t y=own|own>>32, z=en|en>>32; y|=y>>16; y|=y>>8; y&=255; z|=z>>16; z|=z>>8; z&=255;
		x[8]+=g*(__builtin_popcountll(own)-__builtin_popcountll(y)); x[9]+=g*__builtin_popcountll(own&(y&~(y<<1|y>>1))*A);
		x[10]+=g*__builtin_popcountll(own&((own&~A)<<7|(own&~(A<<7))<<9)); x[11]+=g*(__builtin_popcountll(bs[b])>1);
		x[12]+=g*__builtin_popcountll(r2&(~y&~z&255)*A); x[13]+=g*__builtin_popcountll(r2&(~y&z&255)*A);
	}
	for (int j=0;j<NX;++j) if (x[j] && !off[j]) { idx[n]=384*KS+j; val[n++]=x[j]; }
	*ph=(p>24?24:p)/24.; return n;
}
static void *run(void *a) {
	Job *J=a; int idx[64]; float val[64]; double ph; memset(J->b,0,sizeof J->b); memset(J->sse,0,sizeof J->sse); memset(J->n,0,sizeof J->n); memset(J->freq,0,sizeof J->freq);
	if (J->grad) memset(J->A,0,sizeof(double)*D*D);
	long B=20000;
	for (long k=J->id*B;k<N;k+=threads*B) for (long i=k;i<k+B && i<N;++i) {
		const Record *r=R+i; if (r->ply<minply) continue;
		int n=feats(r,idx,val,&ph), hold=(i/B)%20==19; double ev=r->stm?-w[D-1]:w[D-1], t;
		for (int j=0;j<n;++j) ev+=val[j]*(ph*w[idx[j]]+(1-ph)*w[F+idx[j]]);
		t=(1-lam)*sig(r->score/K)+lam*r->result/2.; double p=sig(ev/Ke), e=t-p, s=p*(1-p)/Ke;
		J->sse[hold]+=e*e; ++J->n[hold];
		if (!J->grad || hold) continue;
		int id[160]; double v[160]; int m=0;
		for (int j=0;j<n;++j) { if (ph>0) { id[m]=idx[j]; v[m++]=val[j]*ph*s; } }
		for (int j=0;j<n;++j) { if (ph<1) { id[m]=F+idx[j]; v[m++]=val[j]*(1-ph)*s; } }
		id[m]=D-1; v[m++]=r->stm?-s:s;
		for (int j=0;j<m;++j) { J->b[id[j]]+=v[j]*e; J->freq[id[j]]+=fabs(v[j]); double *row=J->A+(long)id[j]*D; for (int l=0;l<m;++l) row[id[l]]+=v[j]*v[l]; }
	}
	return NULL;
}
static Job J[MaxT];
static void pass(int grad) {
	pthread_t t[MaxT];
	for (int i=0;i<threads;++i) { if (!J[i].A) J[i].A=malloc(sizeof(double)*D*D); J[i].id=i; J[i].grad=grad; pthread_create(&t[i],NULL,run,&J[i]); }
	for (int i=0;i<threads;++i) pthread_join(t[i],NULL);
	for (int i=1;i<threads;++i) {
		for (int j=0;j<2;++j) { J[0].sse[j]+=J[i].sse[j]; J[0].n[j]+=J[i].n[j]; }
		if (grad) { for (int j=0;j<D;++j) { J[0].b[j]+=J[i].b[j]; J[0].freq[j]+=J[i].freq[j]; } for (long j=0;j<(long)D*D;++j) J[0].A[j]+=J[i].A[j]; }
	}
}
static void solve(double *A, double *b) { // Cholesky, in place
	for (int i=0;i<D;++i) for (int j=0;j<=i;++j) {
		double s=A[(long)i*D+j]; const double *x=A+(long)i*D, *y=A+(long)j*D;
		for (int k=0;k<j;++k) s-=x[k]*y[k];
		if (i==j) { if (s<=0) { fprintf(stderr,"not positive definite\n"); exit(1); } A[(long)i*D+i]=sqrt(s); } else A[(long)i*D+j]=s/A[(long)j*D+j];
	}
	for (int i=0;i<D;++i) { double s=b[i]; for (int k=0;k<i;++k) s-=A[(long)i*D+k]*b[k]; b[i]=s/A[(long)i*D+i]; }
	for (int i=D-1;i>=0;--i) { double s=b[i]; for (int k=i+1;k<D;++k) s-=A[(long)k*D+i]*b[k]; b[i]=s/A[(long)i*D+i]; }
}
static char zones[4096];
static void zonesRead(char *l) { char *q=l; for (int i=0;i<64;++i) { int a=strtol(q,&q,10), b=strtol(q,&q,10); zoneOf[i]=a*2+b; } }
static void evalRead(const char *path) { // (one set of tables is copied to all KS)
	FILE *f=fopen(path,"r"); char n[64], z[4096]; int a, b, sets=0; if (!f) { perror(path); exit(1); }
	while (fscanf(f,"%63s",n)==1) {
		if (!strcmp(n,"tempo")) { if (fscanf(f,"%d",&a)==1) w[D-1]=a; }
		else if (!strcmp(n,"zones")) { if (!fgets(z,sizeof z,f)) exit(1); if (!*zones) { strcpy(zones,z); zonesRead(zones); } }
		else if (!strcmp(n,"set")) { if (fscanf(f,"%d",&a)!=1 || a>=KS) { fprintf(stderr,"more sets of tables than sets=\n"); exit(1); }
			int o=a*384; ++sets; for (int i=0;i<384;++i) { if (fscanf(f,"%d %d",&a,&b)!=2) exit(1); w[o+i]=a; w[F+o+i]=b; } }
		else { int j=0; while (j<NX && strcmp(n,Xname[j])) ++j; if (j==NX || fscanf(f,"%d %d",&a,&b)!=2) { fprintf(stderr,"what is %s?\n",n); exit(1); } w[384*KS+j]=a; w[F+384*KS+j]=b; }
	}
	if (sets==1) for (int i=384;i<384*KS;++i) { w[i]=w[i-384]; w[F+i]=w[F+i-384]; }
	fclose(f);
}
static void clip(double *W, const double *FR, const char *what) { // a piece's values in all sets into a span of 255, losing as little as possible
	int lo=99999, hi=-99999, at=0, N64=64*KS; double best=1e300, v[64*MaxK], fr[64*MaxK];
	for (int i=0;i<N64;++i) { v[i]=W[i/64*384+i%64]; fr[i]=FR[i/64*384+i%64]; }
	for (int i=0;i<N64;++i) { int x=lround(v[i]); if (x<lo) lo=x; if (x>hi) hi=x; v[i]=x; }
	if (hi-lo<=255) return;
	for (int b=lo;b<=hi-255;++b) { double c=0; for (int i=0;i<N64;++i) { double d=v[i]<b?b-v[i]:v[i]>b+255?v[i]-b-255:0; c+=fr[i]*d*d; } if (c<best) { best=c; at=b; } }
	int n=0; for (int i=0;i<N64;++i) { if (v[i]<at) { v[i]=at; ++n; } if (v[i]>at+255) { v[i]=at+255; ++n; } }
	for (int i=0;i<N64;++i) W[i/64*384+i%64]=v[i];
	printf("clipped %s: span %d, %d values\n",what,hi-lo,n);
}
int main(int argc, char **argv) {
	const char *out=NULL; double ridge=1e-5; int iters=5; long cap=0;
	for (int i=1;i<argc;++i) {
		char *a=argv[i], *v=strchr(a,'='); if (!v) { fprintf(stderr,"what is %s?\n",a); return 1; } ++v;
		if (!strncmp(a,"sets=",5)) { KS=atoi(v); F=384*KS+NX; D=2*F+1; } else if (!strncmp(a,"zones=",6)) { // (from an evaluation file)
			FILE *f=fopen(v,"r"); char l[4096]; if (!f) { perror(v); return 1; } while (fgets(l,sizeof l,f)) if (!strncmp(l,"zones",5)) { strcpy(zones,l+5); zonesRead(zones); } fclose(f); }
		else if (!strncmp(a,"eval=",5)) evalRead(v); else if (!strncmp(a,"out=",4)) out=v; else if (!strncmp(a,"terms=",6)) { for (char *t=strtok(v,",");t;t=strtok(NULL,",")) for (int j=0;j<NX;++j) if (!strcmp(t,Xname[j])) off[j]=0; } else if (!strncmp(a,"lam=",4)) lam=atof(v);
		else if (!strncmp(a,"K=",2)) K=atof(v); else if (!strncmp(a,"Ke=",3)) Ke=atof(v); else if (!strncmp(a,"ridge=",6)) ridge=atof(v); else if (!strncmp(a,"iters=",6)) iters=atoi(v);
		else if (!strncmp(a,"threads=",8)) threads=atoi(v); else if (!strncmp(a,"scale=",6)) scale=atof(v); else if (!strncmp(a,"minply=",7)) minply=atoi(v);
		else if (!strncmp(a,"data=",5)) {
			FILE *f=fopen(v,"rb"); if (!f) { perror(v); return 1; } fseek(f,0,SEEK_END); long n=ftell(f)/sizeof(Record); rewind(f);
			R=realloc(R,(cap+=n)*sizeof(Record)); if (!R || fread(R+N,sizeof(Record),n,f)!=(size_t)n) return 1; N+=n; fclose(f);
		} else { fprintf(stderr,"what is %s?\n",a); return 1; }
	}
	if (K==0) { // by golden section
		double lo=60, hi=600;
		for (int i=0;i<25;++i) {
			double c[2], m[2]={lo+.382*(hi-lo),lo+.618*(hi-lo)};
			for (int j=0;j<2;++j) { double s=0; for (long k=0;k<N;k+=7) { double e=R[k].result/2.-sig(R[k].score/m[j]); s+=e*e; } c[j]=s; }
			if (c[0]<c[1]) hi=m[1]; else lo=m[0];
		}
		K=(lo+hi)/2;
	}
	if (Ke==0) Ke=K;
	printf("%ld positions, K %.0f (evaluation %.0f), lam %.2f\n",N,K,Ke,lam);
	{ long bad=0; for (long i=0;i<N;i+=1001) { int id[64]; float v[64]; double ph, e=R[i].stm?-w[D-1]:w[D-1]; int n=feats(R+i,id,v,&ph); for (int j=0;j<n;++j) e+=v[j]*(ph*w[id[j]]+(1-ph)*w[F+id[j]]); if (fabs(e-R[i].eval)>2.5) ++bad; } printf("check: %ld of %ld evaluations differ from the engine's\n",bad,N/1001+1); }
	memcpy(prior,w,sizeof w);
	for (int it=0;;++it) {
		pass(it<iters); printf("%d: train %.6f hold %.6f\n",it,J[0].sse[0]/J[0].n[0],J[0].sse[1]/J[0].n[1]); fflush(stdout);
		if (it==iters) break;
		double *A=J[0].A, *b=J[0].b, l=ridge*J[0].n[0]/(16*Ke*Ke);
		memcpy(freq,J[0].freq,sizeof freq);
		for (int i=0;i<D;++i) { A[(long)i*D+i]+=l; b[i]-=l*(w[i]-prior[i]); }
		solve(A,b); for (int i=0;i<D;++i) w[i]+=b[i];
	}
	static const char T[]="BRQPNK"; char nm[8];
	for (int i=0;i<D;++i) w[i]=round(w[i]*scale);
	for (int p=0;p<2;++p) for (int t=0;t<6;++t) { sprintf(nm,"%s %c",p?"eg":"mg",T[t]); clip(w+p*F+t*64,freq+p*F+t*64,nm); }
	pass(0); if (scale==1) printf("as written: hold %.6f\n",J[0].sse[1]/J[0].n[1]);
	if (out) {
		FILE *f=fopen(out,"w"); if (!f) { perror(out); return 1; }
		fprintf(f,"tempo %.0f\nzones%s",w[D-1],zones);
		for (int k=0;k<KS;++k) { fprintf(f,"set %d\n",k); for (int t=0;t<6;++t) { for (int s=0;s<64;++s) fprintf(f,"%.0f %.0f ",w[k*384+t*64+s],w[F+k*384+t*64+s]); fputc('\n',f); } }
		for (int j=0;j<NX;++j) if (!off[j]) fprintf(f,"%s %.0f %.0f\n",Xname[j],w[384*KS+j],w[F+384*KS+j]);
		fclose(f);
	}
	for (int p=0;p<2;++p) { printf("%s:",p?"eg":"mg"); for (int t=0;t<6;++t) { double s=0,n=0; for (int i=0;i<64;++i) { s+=w[p*F+t*64+i]*freq[p*F+t*64+i]; n+=freq[p*F+t*64+i]; } printf(" %c %.0f",T[t],s/n); } for (int j=0;j<NX;++j) if (!off[j]) printf(" %s %.0f",Xname[j],w[p*F+384*KS+j]); puts(""); }
	return 0;
}
