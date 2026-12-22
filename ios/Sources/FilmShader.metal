// Filmový shader Qamery v Metalu – přepis FS a HS z docs/preview/index.html (WebGL), aby hledáček, fotka i klip šly stejným výpočtem.
// Hodnoty (uniformy) počítá web (Engine.render se zápisem do rec) a posílá je appce; pořadí v poli U = FilmShader.table.
// Souřadnice: vUv i textury mají počátek vlevo nahoře (ve WebGL vlevo dole) – výpočet nezávisí na směru osy y.
// Mimo hledáček z appky (web kreslí sám): hloubka, infra, dither / pixel art, zebra, vintage blesk, stará záře (gv 1).
#include <metal_stdlib>
using namespace metal;

#define uZoom U[0]
#define uTime U[1]
#define uStatic U[2]
#define uExp U[3]
#define uTemp U[4]
#define uTint U[5]
#define uCon U[6]
#define uSat U[7]
#define uStr U[8]
#define uHal U[9]
#define uBloom U[10]
#define uVig U[11]
#define uFade U[12]
#define uSharp U[13]
#define uShad U[14]
#define uHil U[15]
#define uGrain U[16]
#define uGFreq U[17]
#define uGSharp U[18]
#define uGChroma U[19]
#define uGClump U[20]
#define uGMot U[21]
#define uGN U[22]
#define uFCon U[23]
#define uFSat U[24]
#define uFFade U[25]
#define uChar U[26]
#define uFSoft U[27]
#define uBToe U[28]
#define uBWL U[29]
#define uTr U[30]
#define uSeed U[31]
#define uGlow U[32]
#define uPol U[33]
#define uLat U[34]
#define uHR U[35]
#define uFBlur U[36]
#define uGV U[37]
#define uFV U[38]
#define uNeg U[39]
#define uApl U[40]
#define uEst U[41]
#define uHV U[42]
#define uLut U[43]
#define uCover float2(U[44], U[45])
#define uRes float2(U[46], U[47])
#define uGE float3(U[48], U[49], U[50])
#define uSh float3(U[51], U[52], U[53])
#define uHi float3(U[54], U[55], U[56])
#define uBW float3(U[57], U[58], U[59])
#define uBTone float3(U[60], U[61], U[62])
#define uGSh float3(U[63], U[64], U[65])
#define uGMid float3(U[66], U[67], U[68])
#define uGHi float3(U[69], U[70], U[71])
#define uTrMs float3(U[72], U[73], U[74])
#define uTrSs float3(U[75], U[76], U[77])
#define uTrMr float3(U[78], U[79], U[80])
#define uTrSr float3(U[81], U[82], U[83])
#define uLF float3(U[84], U[85], U[86])
#define uHsl(i) float3(U[87+3*(i)], U[87+3*(i)+1], U[87+3*(i)+2])
#define uPeak U[111]
#define uGP U[112]
#define uNV U[113]
#define uUmF U[114]
#define uNH float4(U[115], U[116], U[117], U[118])
#define uHE U[119]
#define uDirA U[120]
#define uZeb U[121]
#define uMk U[122]
#define uMS float4(U[123], U[124], U[125], U[126])
#define uMK float4(U[127], U[128], U[129], U[130])
#define uMB float4(U[131], U[132], U[133], U[134])
#define uMD float4(U[135], U[136], U[137], U[138])
#define uMH float4(U[139], U[140], U[141], U[142])
#define uMW float4(U[143], U[144], U[145], U[146])
#define uVFlash U[147]
#define uIR U[148]
#define uIRHue U[149]
#define uTF U[150]
#define uDHal U[151]
#define uFocus U[152]
#define uDAmt U[153]
#define uWide U[154]
#define uHdr U[157]
#define uMist U[155]
#define uMistP U[156]
#define HALK 1.4
#define HALG 1.7
#define BLOOMG 0.8
#define FLO -8.0
#define FHI 6.0

struct VO { float4 pos [[position]]; float2 uv; };
vertex VO qvert(uint vid [[vertex_id]]) {
    float2 p = float2(float(vid & 1u), float(vid >> 1u));
    VO o; o.pos = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0); o.uv = p; return o;
}
constexpr sampler SM(filter::linear, mip_filter::linear, address::clamp_to_edge);
constexpr sampler S0(filter::linear, address::clamp_to_edge);
constant float HC[8] = { 0.0, 0.083, 0.166, 0.333, 0.5, 0.625, 0.75, 0.875 };

inline float ss(float a, float b, float x) { float t = clamp((x - a) / (b - a), 0.0, 1.0); return t * t * (3.0 - 2.0 * t); }
inline float gmod(float x, float y) { return x - y * floor(x / y); }
inline float sq(float x) { return x * x; }
inline float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
inline uint pcg(uint v) { uint s = v * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
inline float hsh(float2 p, float seed) { int2 q = int2(floor(p)) + 65536; return float(pcg(uint(q.x) + pcg(uint(q.y) + pcg(uint(seed))))) * (1.0 / 4294967295.0); }
float vnoise(float2 p, float seed) { float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hsh(i, seed), hsh(i + float2(1, 0), seed), f.x), mix(hsh(i + float2(0, 1), seed), hsh(i + float2(1, 1), seed), f.x), f.y) * 2.0 - 1.0; }
float grainN(float2 p, float seed) {
    const float2x2 R1 = float2x2(float2(0.8, -0.6), float2(0.6, 0.8)), R2 = float2x2(float2(-0.47, -0.88), float2(0.88, -0.47)), R3 = float2x2(float2(0.31, 0.95), float2(-0.95, 0.31));
    return vnoise(R1 * p, seed) * 0.5 + vnoise(R2 * p * 1.37 + float2(5.2, 1.3), seed) * 0.32 + vnoise(R3 * p * 2.71 + float2(9.7, 3.1), seed) * 0.18; }
float3 cellN(float2 i, float seed) { int2 q = int2(i) + 65536; uint h = pcg(uint(q.x) + pcg(uint(q.y) + pcg(uint(seed) + 977u))); uint h2 = pcg(h), h3 = pcg(h2);
    return (float3(float(h), float(h2), float(h3)) * (1.0 / 4294967295.0) - 0.5) * 3.4641; }
// grv 4: zrno z částic (viz gLayer ve webu) – dvě populace zrn po vrstvách, kotoučky vyvolané podle expozice vrstvy
#define GPN 1.08
float gLayer(float2 p, float lg, float sz, uint salt, constant float* U) { float acc = 0.0, gpp = uGN / uRes.y;
    for (int pop = 0; pop < 2; pop++) { float s = pop == 0 ? sz : sz * 2.3, P = clamp(0.5 + 0.11 * (lg + (pop == 0 ? 0.0 : 1.6)), 0.07, 0.93), aa = max(gpp / s, 0.06);
        float2 q = p / s, i0 = floor(q); float a = 0.0;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { float2 c = i0 + float2(float(x), float(y)); int2 ci = int2(c) + 65536;
            uint h = pcg(uint(ci.x) + pcg(uint(ci.y) + pcg(salt + uint(pop) * 7919u + uint(uSeed)))), h2 = pcg(h), h3 = pcg(h2);
            float2 ctr = c + float2(float(h & 65535u), float(h >> 16u)) * (1.0 / 65535.0); float r = 0.42 * exp(0.7 * (float(h2 & 65535u) * (1.0 / 65535.0) - 0.5));
            a += clamp((r - length(q - ctr)) / aa + 0.5, 0.0, 1.0) * ((float(h3) * (1.0 / 4294967295.0) < P ? 1.0 : 0.0) - P); }
        acc += a * rsqrt(P * (1.0 - P)) * (pop == 0 ? 1.0 : 0.6); }
    return acc * GPN; }
float3 negGrain(float2 vUv, constant float* U, float3 lg) {
    float t = uStatic > 0.5 ? 0.0 : floor(uTime * 24.0);
    float2 p = vUv * float2(uRes.x / uRes.y, 1.0) * uGN + float2(gmod(t * 37.0, 911.0), gmod(t * 91.0, 673.0)); float3 n;
    if (uGP > 0.5) n = float3(gLayer(p, lg.r, 1.3, 11u, U), gLayer(p + 17.3, lg.g, 1.17, 23u, U), gLayer(p + 41.9, lg.b, 1.56, 37u, U));
    else { float2 i = floor(p), f = fract(p);
        n = mix(mix(cellN(i, uSeed), cellN(i + float2(1, 0), uSeed), f.x), mix(cellN(i + float2(0, 1), uSeed), cellN(i + float2(1, 1), uSeed), f.x), f.y) * 1.5; }
    return float3(n.r + n.g * 0.12 + n.b * 0.1, n.g + n.r * 0.10 + n.b * 0.12, n.b + n.g * 0.1 + n.r * 0.1) * uGE; }
float3 rgb2hsv(float3 c) { float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0); float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
    float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r)); float d = q.x - min(q.w, q.y);
    return float3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x); }
float3 hsv2rgb(float3 c) { float3 p = abs(fract(c.xxx + float3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0); return c.z * mix(float3(1.0), clamp(p - 1.0, float3(0.0), float3(1.0)), c.y); }
inline float shd1(float v) { return min(v, 0.62) + 0.36 * (1.0 - exp(-max(v - 0.62, 0.0) / 0.36)); }
inline float3 shd(float3 v) { return float3(shd1(v.r), shd1(v.g), shd1(v.b)); }
/* 10bit originál v logu (uHdr): nad 0,985 pokračuje rameno logaritmicky (0,05 na EV od 2,0805 = konec ramene) → světla až +6 EV;
   staré zdroje (uHdr 0) přesně jako dřív (strop 0,985) */
float3 unSh0(float3 x, float hd) { float m = max(x.r, max(x.g, x.b)); if (m <= 0.55) return x;
    if (hd > 0.5 && m > 0.985) return x * (2.0805 * exp2((m - 0.985) / 0.05) / m);
    float fm = min(m, 0.985);
    float n = 0.55 - 0.45 * log(max(1.0 - (fm - 0.55) / 0.45, 1e-4)); return x * (n / m); }
#define unShoulder(x) unSh0((x), uHdr)
float3 shTone(float3 x, constant float* U, float gShL, float gTF) { x *= exp2(gTF * uTF); if (uShad == 0.0 && uHil == 0.0) return x; float lg = mix(log2(max(luma(x), 1e-5) / 0.18), gShL, 0.7);
    float ws = 1.0 - ss(-4.5, 0.3, lg), wh = ss(0.0, 3.2, lg); return x * exp2(uShad * ws * 1.6 + uHil * wh * 1.8); }
float3 skinWarm(float3 c) { float3 h = rgb2hsv(clamp(c, float3(0.0), float3(1.0))); float d = abs(h.x - 0.065); d = min(d, 1.0 - d);
    float w = max(0.0, 1.0 - d / 0.055) * ss(0.1, 0.28, h.y) * (1.0 - ss(0.7, 0.95, h.y)) * ss(0.08, 0.3, h.z);
    if (w <= 0.0) return c; h.x = fract(mix(h.x, 0.058, 0.35 * w)); h.y = clamp(h.y * (1.0 + 0.1 * w), 0.0, 1.0); h.z *= 1.0 - 0.035 * w; return hsv2rgb(h); }
float aplEv(float lg) { return min(2.4, 2.2 * exp2(-(lg + 7.6) / 1.8)) * (1.0 - ss(-4.6, -2.7, lg)) - 0.22 * exp(-sq((lg + 1.8) / 0.8)) + 1.2 * ss(-0.3, 1.0, lg); }
float aplSat(float lg) { return lg < -5.0 ? mix(0.5, 0.6, ss(-7.0, -5.0, lg)) : mix(0.6, 0.75, ss(-4.5, -2.0, lg)); }
float3 aplInv(float3 x, float k) { float L = max(luma(x), 1e-5), lg = log2(L);
    x = max(float3(L) + (x - float3(L)) * mix(1.0, aplSat(lg), k), float3(0.0)); return x * exp2(aplEv(lg) * k); }
float3 aplFwd(float3 x, float k) { float lx = log2(max(luma(x), 1e-5)), lg = lx; lg = lx - aplEv(lg) * k; lg = lx - aplEv(lg) * k; lg = lx - aplEv(lg) * k;
    x *= exp2(-aplEv(lg) * k); float L = max(luma(x), 1e-5); return max(float3(L) + (x - float3(L)) / mix(1.0, aplSat(lg), k), float3(0.0)); }
inline float3 lut3(texture3d<float> lut, float3 t) { return lut.sample(S0, clamp(t, float3(0.0), float3(1.0)) * (32.0 / 33.0) + 0.5 / 33.0).rgb; }
inline float3 toP3(float3 c) { return float3(dot(c, float3(0.8225337, 0.1775458, 0.0)), dot(c, float3(0.0331171, 0.9668481, 0.0)), dot(c, float3(0.0170564, 0.0724006, 0.9104893))); }
inline float3 spow(float3 c) { return sign(c) * pow(abs(c), float3(2.2)); }
float3 filmLog(float3 lin, float2 vUv, constant float* U, texture3d<float> lut, float gShL, thread float& gLgT, float3 gDir, float gTF, texture3d<float> lutW) {
    float3 x = unShoulder(max(lin * exp2(-uExp), float3(uWide > 0.5 ? -64.0 : 0.0)));
    if (uApl > 0.0) x = aplInv(x, uApl); else if (uApl < 0.0) x = aplFwd(x, -uApl);
    x = shTone(x * exp2(uExp), U, gShL, gTF);
    float wd = uWide > 0.5 ? ss(0.004, 0.04, -min(x.r, min(x.g, x.b)) / max(max(x.r, max(x.g, x.b)), 1e-5)) : 0.0; // jak moc je barva mimo Rec.709 (0 = běžná)
    float3 xs = mix(float3(luma(x)), x, 1.0 + uSat); x = max(xs, float3(0.0));
    float3 lg = log2(max(x, float3(1e-6)) / 0.18) * (1.0 + uCon * 0.5) + gDir;
    float3 gn = float3(0.0);
    if (uGE.g > 0.0) { float gm = dot(lg, float3(0.3, 0.5, 0.2)); gn = negGrain(vUv, U, lg) * (1.0 + 0.75 * ss(-1.3, -3.6, gm)) * (1.0 - 0.8 * ss(3.0, 5.0, gm)); lg += gn; }
    gLgT = dot(lg, float3(0.3, 0.5, 0.2)); float3 t = clamp((lg - FLO) / (FHI - FLO), float3(0.0), float3(1.0));
    float3 o = lut3(lut, t);
    if (wd > 0.0) { /* sytá světla (LED, neon) mimo Rec.709: tatáž simulace filmu, tabulka se vstupem v Display P3; běžné barvy sem nejdou */
        float3 lw = log2(max(toP3(xs), float3(1e-6)) / 0.18) * (1.0 + uCon * 0.5) + gDir + gn;
        o = mix(o, lut3(lutW, clamp((lw - FLO) / (FHI - FLO), float3(0.0), float3(1.0))), wd); }
    return uNeg > 0.5 ? skinWarm(o) : o; }
// nv 1 – prostorové jevy v negativu (viz web)
inline float3 shF0(float3 x, float hd) { float m = max(x.r, max(x.g, x.b)); if (m <= 0.55) return x;
    float n = (hd > 0.5 && m > 2.0805) ? 0.985 + 0.05 * log2(m / 2.0805) : 0.55 + 0.45 * (1.0 - exp(-(m - 0.55) / 0.45)); return x * (n / m); }
#define shoulderF(x) shF0((x), uHdr)
inline float3 nLin(texture2d<float> tex, float2 uv, float L, constant float* U) { return unShoulder(spow(max(tex.sample(SM, uv, level(L)).rgb, float3(uWide > 0.5 ? -8.0 : 0.0)))); }
float3 nGb(texture2d<float> tex, float2 uv, float s, float2 tsz, constant float* U) { if (s < 0.3) return nLin(tex, uv, 0.0, U); float L = max(0.0, log2(s) + 0.4); float2 d = float2(s * 1.2) / tsz; float3 a = nLin(tex, uv, L, U) * 0.2;
    for (int i = 0; i < 8; i++) { float an = float(i) * 0.7854 + 0.39; a += nLin(tex, uv + float2(cos(an), sin(an)) * d, L, U) * 0.1; } return a; }
inline float3 nLg(texture2d<float> tex, float2 uv, float L, float3 K, constant float* U) { return log2(max(nLin(tex, uv, L, U) * K, float3(1e-5)) / 0.18); }
inline float nSl(float lg) { return ss(-7.5, -4.5, lg) * (1.0 - ss(5.0, 7.5, lg)); }
float3 lookOf(float3 s, float2 vUv, constant float* U, texture3d<float> lut, float gShL, float gTF, texture3d<float> lutW) {
    float3 l = pow(max(s, float3(0.0)), float3(2.2)) * exp2(uExp) * float3(1.0 + uTemp * 0.22, 1.0 + uTint * 0.1, 1.0 - uTemp * 0.22);
    float3 c = pow(l / (1.0 + l * 0.06 * uStr), float3(1.0 / 2.2));
    c = (c - 0.5) * (1.0 + uCon * 0.55) + 0.5; c = mix(float3(luma(c)), c, 1.0 + uSat); float3 f = c; float dummy = 0.0;
    if (uLut > 0.5) f = uFV > 1.5 ? filmLog(l, vUv, U, lut, gShL, dummy, float3(0.0), gTF, lutW) : lut3(lut, f);
    if (uBW.r + uBW.g + uBW.b > 0.01) f = float3(dot(clamp(f, float3(0.0), float3(1.0)), uBW)) * uBTone;
    return clamp(mix(c, f, uStr), float3(0.0), float3(1.0)); }

fragment float4 qfilm(VO in [[stage_in]], constant float* U [[buffer(0)]], texture2d<float> tex [[texture(0)]], texture2d<float> curve [[texture(1)]],
                      texture3d<float> lut [[texture(2)]], texture2d<float> hlT [[texture(3)]], texture2d<float> zbT [[texture(4)]], texture2d<float> mkT [[texture(5)]], texture2d<float> mdT [[texture(6)]],
                      texture2d<float> tfT [[texture(7)]], texture2d<float> dpT [[texture(8)]], texture3d<float> lutW [[texture(9)]]) {
    float2 vUv = in.uv, q = vUv - 0.5;
    float2 uv = q * uCover / uZoom + 0.5;
    float2 tsz0 = float2(tex.get_width(), tex.get_height());
    float3 col = tex.sample(SM, uv).rgb;
    if (uSharp > 0.0) { float2 px = 1.0 / tsz0; float3 bl = (tex.sample(SM, uv + float2(px.x, 0)).rgb + tex.sample(SM, uv - float2(px.x, 0)).rgb + tex.sample(SM, uv + float2(0, px.y)).rgb + tex.sample(SM, uv - float2(0, px.y)).rgb) * 0.25;
        col += (col - bl) * uSharp * 1.5; }
    if (uFBlur > 0.0) col = mix(col, tex.sample(SM, uv, level(max(0.0, log2(tsz0.y * 0.0007)))).rgb, uFBlur);
    col = mix(col, (col - uTrMs) / max(uTrSs, float3(0.03)) * uTrSr + uTrMr, uTr);
    float3 lin = spow(max(col, float3(uWide > 0.5 ? -8.0 : 0.0))) * exp2(uExp); // širší vstup: záporné složky = barvy mimo Rec.709
    float gShL = 0.0, gLgT = 0.0, gLgD = 0.0, gTF = 0.0;
    if (uShad != 0.0 || uHil != 0.0) { float3 bc = pow(max(tex.sample(SM, uv, level(max(0.0, log2(tsz0.y * 0.012)))).rgb, float3(0.0)), float3(2.2));
        if (uFV > 1.5) bc = unShoulder(bc); gShL = log2(max(luma(bc * exp2(uExp)), 1e-5) / 0.18); }
    if (uTF > 0.0) gTF = tfT.sample(S0, uv).r * 8.0 - 4.0; // tone fusion: mapa zisku v EV (R = (G + 4) / 8)
    lin *= float3(1.0 + uTemp * 0.22, 1.0 + uTint * 0.1, 1.0 - uTemp * 0.22);
    float3 lin0 = lin; // před maskami / filtrem / exp. negativu / bleskem – z poměru se pozná místní zisk
    /* masky (jen nativní editor): lokální expozice / teplota / sytost / kontrast na světle scény před filmem – jako upravit scénu před focením.
       R = předmět, G = obloha, B = pozadí (1 − předmět + štětec); masky se sčítají (jako Lightroom) */
    if (uMk > 0.5) { float4 mk = mkT.sample(SM, uv); float ws = mk.r, wk = mk.g, wb = mk.b, wd = mdT.sample(SM, uv).r;
        float4 a = uMS * ws + uMK * wk + uMB * wb + uMD * wd; /* hloubka = vlastní textura (blízko = 1) */
        float4 mw4 = float4(ws, wk, wb, wd); float mh = dot(uMH, mw4), msd = dot(uMW, mw4);
        if (mh != 0.0 || msd != 0.0) { /* světla / stíny v masce: jako shTone, váha z jasu okolí */
            float3 bc = pow(max(tex.sample(SM, uv, level(max(0.0, log2(tsz0.y * 0.012)))).rgb, float3(0.0)), float3(2.2));
            if (uFV > 1.5) bc = unShoulder(bc);
            float lg = mix(log2(max(luma(lin), 1e-5) / 0.18), log2(max(luma(bc * exp2(uExp)), 1e-5) / 0.18), 0.7);
            lin *= exp2(msd * (1.0 - ss(-4.5, 0.3, lg)) * 1.6 + mh * ss(0.0, 3.2, lg) * 1.8); }
        lin *= exp2(a.x) * float3(1.0 + a.y * 0.22, 1.0, 1.0 - a.y * 0.22);
        float ml = luma(lin); lin = max(float3(ml) + (lin - float3(ml)) * (1.0 + a.z), float3(0.0));
        if (a.w != 0.0) { float pv = 0.18 * exp2(uExp); lin = pv * pow(max(lin, float3(1e-6)) / pv, float3(1.0 + a.w * 0.5)); } }
    if (uFV < 1.5) lin = shTone(lin, U, gShL, gTF);
    lin *= uLF;
    if (uPol > 0.0 || uLat != 0.0) lin = max(lin, float3(0.0));
    if (uPol > 0.0) { float sk = ss(0.04, 0.3, (lin.b - max(lin.r, lin.g)) / (lin.b + 0.02)); lin *= mix(float3(1.0), float3(0.48, 0.56, 0.78), sk * uPol);
        float pl = luma(lin); lin = max(mix(float3(pl), lin, 1.0 + 0.2 * uPol), float3(0.0)); lin *= 1.0 - 0.12 * uPol * ss(0.5, 1.3, pl); }
    if (uLat != 0.0) {
        float t = 0.012, s2 = 0.015, g = exp2(uLat), mm = 0.18 * g;
        float3 m = lin * g, d = m * m / (m + t); d /= 1.0 + d * s2; float dm = mm * mm / (mm + t); dm /= 1.0 + dm * s2;
        float3 d0 = lin * lin / (lin + t); d0 /= 1.0 + d0 * s2; float b0 = 0.0324 / 0.192; b0 /= 1.0 + b0 * s2;
        lin *= (d / dm) / max(d0 / b0, float3(1e-5));
        float un = max(-uLat, 0.0), ov = max(uLat, 0.0), ll = luma(lin);
        lin += float3(0.004, 0.008, 0.007) * un * (1.0 - ss(0.0, 0.2, ll));
        lin = max(mix(float3(ll), lin, 1.0 - 0.07 * un + 0.04 * ov), float3(0.0)); }
    if (uVFlash > 0.0) { float far0 = uRes.x / uRes.y; float2 fq = q * float2(far0 > 1.0 ? far0 : 1.0, far0 > 1.0 ? 1.0 : 1.0 / far0); float fall = exp(-dot(fq, fq) * 3.4); // vintage blesk
        lin *= mix(1.0, 0.5 + 1.35 * fall, uVFlash); lin *= mix(float3(1.0), float3(1.12, 1.0, 0.8), uVFlash * (0.4 + 0.6 * fall)); }
    /* mist filtr před objektivem (model spektrafilmu, diffusion.py): E = (1 − p)·E + p·(K * E), K = jádro + halo + bloom
       z exponenciál v µm políčka; halo teplé venku, studené uvnitř (energie po kanálech zachovaná). Na světle scény, ze zdroje jen rozdíl
       proti ostrému zdroji (ať zůstanou úpravy), světla nad bílou z mapy světel. uMist 1 = Glimmerglass, 2 = Black Pro-Mist, 3 = CineBloom */
    /* místní zisk úprav (masky, polarizační, exp. negativu, blesk): okolí ze zdroje ho nezná → násobí se jím K, ať rovnoměrně upravená plocha
       nevypadá pro DIR / rozptyl / mist jako kontrast (dřív maska +1 EV dala +1,4–1,6 EV) */
    float3 gN = clamp((lin + 1e-3) / (lin0 * uLF + 1e-3), float3(0.0625), float3(16.0));
    if (uMist > 0.5 && uMistP > 0.0) {
        float ppu = tsz0.y / (uUmF * uZoom / uCover.y); int fm = int(uMist + 0.5);
        float lc = fm == 1 ? 10.0 : (fm == 2 ? 16.0 : 20.0), lh = fm == 1 ? 50.0 : (fm == 2 ? 95.0 : 200.0), lb = fm == 1 ? 260.0 : (fm == 2 ? 380.0 : 1000.0);
        float al = fm == 1 ? 3.2 : (fm == 2 ? 3.5 : 2.5), wc = fm == 1 ? 0.6 : (fm == 2 ? 0.4 : 0.22), wh = fm == 1 ? 0.3 : (fm == 2 ? 0.47 : 0.3), warm = fm == 1 ? 0.0 : (fm == 2 ? 0.65 : 0.85);
        float bs = fm == 3 ? 2.5 : 2.5, b1 = pow(bs, al - 2.0); float wb1 = b1 / (1.0 + b1), wb2 = 1.0 / (1.0 + b1); // bloom r^-alfa: vnitřní / vnější složka
        float3 K = exp2(uExp) * float3(1.0 + uTemp * 0.22, 1.0 + uTint * 0.1, 1.0 - uTemp * 0.22) * uLF * gN;
        float2 hs = float2(hlT.get_width(), hlT.get_height()); float3 sh0 = nLin(tex, uv, 0.0, U);
        float lam[5] = { lc, lh / 1.6, lh * 1.6, lb / bs, lb * bs };
        float3 ow = clamp(0.5 + 0.5 * warm * float3(1.3, 0.15, -1.45), float3(0.0), float3(1.0)); // podíl vnějšího hala po kanálech
        float3 wgt[5] = { float3(wc), wh * (1.0 - ow), wh * ow, float3((1.0 - wc - wh) * wb1), float3((1.0 - wc - wh) * wb2) };
        float3 acc = float3(0.0);
        for (int i = 0; i < 5; i++) { float s = 1.8 * lam[i] * ppu; float sh = s * hs.y / tsz0.y; float Lh = max(0.0, log2(max(sh, 1.0)) + 0.4);
            acc += (nGb(tex, uv, s, tsz0, U) + float3(hlT.sample(SM, uv, level(Lh)).a * 0.0 /* bez energie z mapy světel: LED rozlévala barvu do bílé, hledáček se zamlžil */)) * wgt[i]; }
        /* na světle scény (rameno vrácené jako blok nv); od pixelu se odečte jen jeho ostrý zdroj, ne energie nad bílou z mapy světel – jinak by malé lampy zčernaly */
        float3 Ee = float3(exp2(uExp)), lu = unShoulder(lin / Ee) + float3(hlT.sample(SM, uv, level(0.0)).a * 0.0 /* bez energie z mapy světel: LED rozlévala barvu do bílé, hledáček se zamlžil */) * (K / Ee); // + vlastní energie nad bílou
        lu = max(lu + uMistP * (acc - sh0 - float3(hlT.sample(SM, uv, level(0.0)).a * 0.0 /* bez energie z mapy světel: LED rozlévala barvu do bílé, hledáček se zamlžil */)) * (K / Ee), lu * (1.0 - uMistP));
        lin = shoulderF(lu) * Ee; }
    float3 gDir = float3(0.0);
    if (uNV > 0.5) {
        float ppu = tsz0.y / (uUmF * uZoom / uCover.y);
        float3 K = exp2(uExp) * float3(1.0 + uTemp * 0.22, 1.0 + uTint * 0.1, 1.0 - uTemp * 0.22) * uLF * gN;
        float3 Ee = float3(exp2(uExp)), K1 = K / Ee, lu = unShoulder(lin / Ee); // jen rozdíl proti ostrému zdroji (jako web)
        float s1 = 0.94 * 9.4 * ppu, s2 = 3.3 * 9.4 * ppu;
        if (s2 > 0.35) lu += (nGb(tex, uv, s1, tsz0, U) * 0.6235 + nGb(tex, uv, s2, tsz0, U) * 0.3765 - nLin(tex, uv, 0.0, U)) * K1 * float3(0.78, 0.65, 0.67) * min(uStr, 1.0);
        if (uHal > 0.001 && uNH.r + uNH.g > 0.0) { float3 hb = float3(0.0); float2 hs = float2(hlT.get_width(), hlT.get_height());
            for (int k = 1; k <= 3; k++) { float sk = uNH.w * sqrt(float(k)), wk = k == 1 ? 0.5714 : (k == 2 ? 0.2857 : 0.1429), sh = sk * ppu * hs.y / tsz0.y, hv = 0.0;
                float Lh = max(0.0, log2(max(sh, 1.0)) - 0.6); float2 dh = float2(sh * 1.2) / hs;
                for (int i = 0; i < 6; i++) { float an = float(i) * 1.0472 + float(k); hv += hlT.sample(SM, uv + float2(cos(an), sin(an)) * dh, level(Lh)).a; }
                hv /= 6.0; if (uEst > 0.5) hv *= 1.0 - ss(0.04, 0.22, hlT.sample(SM, uv, level(Lh + 2.0)).a);
                hb += (nGb(tex, uv, sk * ppu, tsz0, U) + float3(hv * uHE)) * K1 * wk; }
            float3 a = uNH.rgb * uHal; lu = (lu + a * hb) / (1.0 + a); }
        float sd = 23.0 * ppu;
        if (sd > 0.25 && uDirA > 0.0) { float3 lc = log2(max(lu * Ee, float3(1e-5)) / 0.18); float L = max(0.0, log2(sd) - 0.6); float2 d = float2(sd * 1.2) / tsz0; float3 lb = nLg(tex, uv, L, K, U) * 0.2;
            for (int i = 0; i < 8; i++) { float an = float(i) * 0.7854 + 0.39; lb += nLg(tex, uv + float2(cos(an), sin(an)) * d, L, K, U) * 0.1; }
            float st = 300.0 * ppu, Lt = max(0.0, log2(st) - 0.6); float2 dt = float2(st) / tsz0; float3 lt = float3(0.0);
            for (int i = 0; i < 4; i++) { float an = float(i) * 1.5708 + 0.78; lt += nLg(tex, uv + float2(cos(an), sin(an)) * dt, Lt, K, U) * 0.25; }
            float3 dl = (lc - mix(lb, lt, 0.06)) * float3(nSl(lc.r), nSl(lc.g), nSl(lc.b));
            gDir = 0.65 * uDirA * float3(dot(dl, float3(0.341, 0.154, 0.171)), dot(dl, float3(0.355, 0.324, 0.225)), dot(dl, float3(0.305, 0.358, 0.273))); }
        lin = shoulderF(lu) * Ee; }
    /* halation (gv 2): práh z mapy světel, rozmazání třemi prstenci vzorků, záře kolem minus světlo samo */
    bool dHal = uDHal > 0.5;
    if (uGV > 1.5 && ((uHal > 0.001 && uNV < 0.5) || dHal)) {
        float2 tsz = float2(hlT.get_width(), hlT.get_height()), ak = float2(tsz.y / tsz.x, 1.0); float hr = 0.0;
        float L1 = log2(max(1.0, 0.005 * uHR * tsz.y)), L2 = log2(max(1.0, 0.012 * uHR * tsz.y)), L3 = log2(max(1.0, 0.026 * uHR * tsz.y));
        float jr = hsh(floor(uv * tsz), uSeed) * 0.6283;
        for (int i = 0; i < 10; i++) { float a = float(i) * 0.6283 + jr; float2 d = float2(cos(a), sin(a)) * ak, e = float2(cos(a + 0.314), sin(a + 0.314)) * ak;
            hr += hlT.sample(SM, uv + d * 0.007 * uHR, level(L1)).a * 0.55 + hlT.sample(SM, uv + e * 0.017 * uHR, level(L2)).a * 0.35 + hlT.sample(SM, uv + d * 0.036 * uHR, level(L3)).a * 0.16; }
        hr /= 10.0; float self = hlT.sample(SM, uv, level(0.0)).a;
        float hl = max(hr - self, 0.0) * HALK;
        if (uHV > 1.5) { hl *= 0.5; if (uEst > 0.5) { float cov = hlT.sample(SM, uv, level(L3 + 1.5)).a; hl *= 1.0 - ss(0.04, 0.22, cov); } }
        float3 hcol = float3(1.0, 0.2, 0.04) * exp2(uExp);
        if (dHal) { float dl = dpT.sample(SM, uv, level(3.5)).r, far = ss(uFocus, uFocus - 0.3, dl); hl *= far; lin += hcol * hl * (1.0 + uDAmt * 5.0); } // hloubková Halation: jen vzdálená světla
        lin += hcol * hl * HALG * uHal / (1.0 + luma(lin) * 5.0); }
    if (uGV > 1.5) { float3 h1 = hlT.sample(SM, uv, level(2.0)).rgb, h2 = hlT.sample(SM, uv, level(3.5)).rgb, h3 = hlT.sample(SM, uv, level(5.0)).rgb;
        float3 bl = (h1 * 0.5 + h2 * 0.8 + h3 * 1.0) * uBloom * BLOOMG * exp2(uExp); lin += bl * (uEst > 0.5 ? 0.4 : 1.0) / (1.0 + lin); }
    else { /* záře do 0.17 (gv 1, beze změny): práh z jasu fotky, bloom z mipmap fotky */
        float3 b1 = pow(max(tex.sample(SM, uv, level(3.0)).rgb, float3(0.0)), float3(2.2)), b2 = pow(max(tex.sample(SM, uv, level(5.0)).rgb, float3(0.0)), float3(2.2)), b3 = pow(max(tex.sample(SM, uv, level(6.5)).rgb, float3(0.0)), float3(2.2));
        if (uHal > 0.001 || dHal) { float2 ak = float2(tsz0.y / tsz0.x, 1.0); float hr = 0.0;
            float L1 = log2(max(1.0, 0.007 * tsz0.y)), L2 = log2(max(1.0, 0.017 * tsz0.y)), L3 = log2(max(1.0, 0.04 * tsz0.y)), jr = hsh(floor(uv * tsz0), uSeed) * 0.6283;
            for (int i = 0; i < 10; i++) { float a = float(i) * 0.6283 + jr; float2 d = float2(cos(a), sin(a)) * ak, e = float2(cos(a + 0.314), sin(a + 0.314)) * ak;
                hr += ss(0.4, 0.9, luma(pow(max(tex.sample(SM, uv + d * 0.01, level(L1)).rgb, float3(0.0)), float3(2.2)))) * 0.5
                    + ss(0.34, 0.85, luma(pow(max(tex.sample(SM, uv + e * 0.024, level(L2)).rgb, float3(0.0)), float3(2.2)))) * 0.38
                    + ss(0.28, 0.8, luma(pow(max(tex.sample(SM, uv + d * 0.055, level(L3)).rgb, float3(0.0)), float3(2.2)))) * 0.26; }
            hr /= 10.0; float self = ss(0.4, 0.9, luma(pow(max(tex.sample(SM, uv, level(0.5)).rgb, float3(0.0)), float3(2.2))));
            float hl = max(hr - self * 1.05, 0.0) + hr * 0.06; float3 hcol = float3(1.0, 0.2, 0.04) * exp2(uExp);
            if (dHal) { float dl = dpT.sample(SM, uv, level(3.5)).r, far = ss(uFocus, uFocus - 0.3, dl); hl *= far; lin += hcol * hl * (1.0 + uDAmt * 5.0); }
            lin += hcol * hl * 5.5 * uHal; }
        lin += (max(b1 - 0.35, 0.0) * 0.7 + max(b2 - 0.22, 0.0) * 1.1 + max(b3 - 0.15, 0.0) * 1.3) * uBloom * 1.6 * exp2(uExp); }
    float3 c = pow(max(lin / (1.0 + lin * 0.06 * uStr), float3(0.0)), float3(1.0 / 2.2));
    c = (c - 0.5) * (1.0 + uCon * 0.55) + 0.5;
    float l = luma(c); c = mix(float3(l), c, 1.0 + uSat);
    float3 f = c; float fl = clamp(luma(f), 0.0, 1.0);
    if (uIR > 0.5) { /* infra (jako web): odhad odrazivosti v IR – zeleň vysoko, nebe a voda nízko; barevné varianty jako Aerochrome */
        float3 x = shd(max(f, float3(0.0))); float lx = luma(x), sat0 = max(x.r, max(x.g, x.b)) - min(x.r, min(x.g, x.b));
        float veg = ss(-0.02, 0.14, x.g - 0.5 * (x.r + x.b)) * ss(0.0, 0.16, sat0) + ss(0.0, 0.2, 0.5 * (x.r + x.g) - x.b) * ss(0.06, 0.3, sat0) * 0.45 * (1.0 - ss(0.0, 0.2, x.r - x.g)); veg = clamp(veg, 0.0, 1.0);
        float blu = ss(-0.02, 0.2, x.b - 0.5 * (x.r + x.g)) * (1.0 - ss(0.72, 0.97, lx));
        float ir = shd1(max(lx * 0.78 + veg * (0.42 + 0.5 * lx) - blu * 0.32, 0.0));
        float3 base = mix(float3(lx), x, 0.45) * float3(1.03, 0.97, 0.98);
        float3 fol = mix(float3(0.78, 0.05, 0.12), float3(1.0, 0.42, 0.46), ss(0.45, 1.0, ir)) * (0.55 + 0.5 * ir);
        float3 sk = float3(0.22, 0.64, 0.66) * (0.55 + 0.55 * lx);
        float3 cir = mix(base, fol, veg); cir = mix(cir, sk, blu * (1.0 - veg));
        if (uIR < 1.5) f = mix(cir, float3(1.0, 0.88, 0.92), 0.32) * 0.9 + 0.07;
        else if (uIR < 2.5) { float g = shd1(max(ir * 1.08 - blu * 0.2, 0.0)); f = float3(g * g * (3.0 - 2.0 * g) * 0.35 + g * 0.65); }
        else if (uIR < 3.5) f = cir;
        else { float g = shd1(max(ir * 1.05 - blu * 0.15, 0.0)); float3 hue = uIRHue > 0.5 ? float3(1.0, 0.72, 0.18) : float3(1.0, 0.16, 0.2); f = mix(float3(g), hue * (0.35 + g * 0.85), veg * 0.92); }
        f = shd(max(f, float3(0.0))) * 0.97; fl = clamp(luma(f), 0.0, 1.0); }
    if (uBW.r + uBW.g + uBW.b > 0.01 && uBWL < 0.5) {
        float y = clamp(dot(clamp(f, float3(0.0), float3(1.0)), uBW), 0.0, 1.0); y = (y - 0.5) * uFCon + 0.5; y = mix(y, y * y * (3.0 - 2.0 * y), clamp(uFCon - 0.9, 0.0, 0.6));
        y = uBToe + clamp(y, 0.0, 1.0) * (1.0 - uBToe - uFFade * 0.4); f = float3(y) * uBTone; fl = y;
    } else if (uLut > 0.5 && uFV > 1.5) { f = filmLog(lin, vUv, U, lut, gShL, gLgT, gDir, gTF, lutW); gLgD = gLgT;
    } else if (uLut > 0.5) { f = lut3(lut, f);
        float fq = clamp(luma(f), 0.0, 1.0); f = mix(float3(fq), f, 1.0 + (uFSat - 1.0) * uChar); f = (f - 0.5) * (1.0 + (uFCon - 1.0) * uChar) + 0.5;
        f += uSh * (1.0 - fq) * (1.0 - fq) * 1.6 * uChar; f *= mix(float3(1.0), mix(float3(1.0), uHi, uChar), ss(0.15, 1.0, fq)); f = uFFade * uChar + f * (1.0 - uFFade * uChar * 1.2);
    } else {
        f = mix(float3(fl), f, uFSat); f = (f - 0.5) * uFCon + 0.5; f = mix(f, f * f * (3.0 - 2.0 * f), 0.25 * (uFCon - 0.85));
        f += uSh * (1.0 - fl) * (1.0 - fl) * 1.6; f *= mix(float3(1.0), uHi, ss(0.15, 1.0, fl)); f = uFFade + f * (1.0 - uFFade * 1.4); }
    if (uFSoft > 0.0) f = mix(f, (f - 0.5) * 0.66 + 0.53, uFSoft);
    c = mix(c, f, uStr);
    if (uGlow > 0.0 && uGV < 1.5) { float3 dg = lookOf(tex.sample(SM, uv, level(4.6)).rgb, vUv, U, lut, gShL, gTF, lutW); c = mix(c, 1.0 - (1.0 - c) * (1.0 - dg * 0.85), uGlow * 0.6); c = mix(c, c * 0.92 + 0.05, uGlow * 0.18); } // glow do 0.17
    else if (uGlow > 0.0) { float3 dg = lookOf(tex.sample(SM, uv, level(4.6)).rgb, vUv, U, lut, gShL, gTF, lutW); float gw = ss(0.4, 0.95, luma(dg));
        c = mix(c, 1.0 - (1.0 - c) * (1.0 - dg * 0.85 * gw), uGlow * 0.6); c = mix(c, c * 0.96 + 0.025, uGlow * 0.15); }
    c = clamp(c, float3(0.0), float3(1.0));
    c = float3(curve.sample(S0, float2(c.r, 0.5)).r, curve.sample(S0, float2(c.g, 0.5)).g, curve.sample(S0, float2(c.b, 0.5)).b);
    float3 h = rgb2hsv(c); float3 adj = float3(0.0);
    for (int i = 0; i < 8; i++) { float d = abs(h.x - HC[i]); d = min(d, 1.0 - d); float w = max(0.0, 1.0 - d / 0.09) * ss(0.04, 0.2, h.y); adj += uHsl(i) * w; }
    h.x = fract(h.x + adj.x * 0.08); h.y = clamp(h.y * (1.0 + adj.y), 0.0, 1.0); h.z = clamp(h.z * (1.0 + adj.z * 0.5), 0.0, 1.0);
    c = hsv2rgb(h);
    float L = luma(c);
    c += uGSh * (1.0 - ss(0.0, 0.45, L)) + uGMid * (1.0 - abs(L - 0.5) * 2.0) * 0.8 + uGHi * ss(0.55, 1.0, L);
    c = c * (1.0 - uFade * 0.22) + uFade * 0.1;
    float ar = uRes.x / uRes.y; float2 vq = q * float2(ar > 1.0 ? ar : 1.0, ar > 1.0 ? 1.0 : 1.0 / ar);
    c *= mix(1.0, ss(0.95, 0.2, length(vq) * 1.15), uVig);
    if (uGrain > 0.0) {
        float2 gp = vUv * float2(ar, 1.0) * uGFreq;
        float t = uStatic > 0.5 ? 0.0 : floor(uTime * 24.0);
        float2 jit = float2(hsh(float2(t, 17.0), uSeed), hsh(float2(t, 71.0), uSeed)) * 997.0;
        float clump = mix(1.0, 0.45 + 1.1 * (vnoise(gp * 0.21 + jit * 0.7, uSeed) * 0.5 + 0.5), uGClump);
        float nm = grainN(gp + jit, uSeed);
        float3 nc = float3(grainN(gp * 1.09 + jit + 11.0, uSeed), grainN(gp * 0.93 + jit + 23.0, uSeed), grainN(gp * 1.04 + jit + 37.0, uSeed));
        float3 n = mix(float3(nm), nc, uGChroma) * clump;
        n = sign(n) * pow(abs(n) * 1.25, float3(1.0 / uGSharp));
        float w = (1.0 - ss(0.6, 1.0, L) * 0.75) * (0.5 + 0.5 * ss(0.0, 0.22, L));
        if (uNeg > 0.5) w = (0.3 + 1.05 * exp(-sq((gLgD + 0.6) / 2.3)) + 0.55 * ss(-2.5, -6.0, gLgD)) * (1.0 - ss(2.5, 5.5, gLgD) * 0.7);
        c += n * uGrain * 0.13 * w + (hsh(in.pos.xy + jit * 3.1, uSeed) - 0.5) * uGrain * 0.006;
        if (uGMot > 0.0) { float2 mp = vUv * float2(ar, 1.0) * 2.3; c += float3(vnoise(mp + 3.0, uSeed), vnoise(mp + 17.0, uSeed), vnoise(mp + 29.0, uSeed)) * 0.045 * uGMot * uGrain; }
    }
    if (uBW.r + uBW.g + uBW.b > 0.01 && uStr > 0.001) c = mix(c, float3(dot(c, float3(0.299, 0.587, 0.114))) * uBTone, clamp(uStr, 0.0, 1.0));
    /* focus peaking (jen hledáček při ručním ostření): ostré hrany zdroje (Sobel jasu, krok = pixel výstupu) červeně jako ve foťácích */
    if (uPeak > 0.0) { float2 t = max(1.0, uPeak) / tsz0, tx = float2(t.x, 0.0), ty = float2(0.0, t.y);
        float gx1 = luma(tex.sample(SM, uv + tx).rgb) - luma(tex.sample(SM, uv - tx).rgb), gy1 = luma(tex.sample(SM, uv + ty).rgb) - luma(tex.sample(SM, uv - ty).rgb);
        float gx3 = luma(tex.sample(SM, uv + 3.0 * tx).rgb) - luma(tex.sample(SM, uv - 3.0 * tx).rgb), gy3 = luma(tex.sample(SM, uv + 3.0 * ty).rgb) - luma(tex.sample(SM, uv - 3.0 * ty).rgb);
        float g1 = length(float2(gx1, gy1)), g3 = length(float2(gx3, gy3));
        float pk = ss(0.6, 0.85, g1 / (g3 + 0.03)) * ss(0.06, 0.12, g1); c = mix(c, float3(1.0, 0.1, 0.08), pk); }
    /* zebra: 1 = přepal senzoru (kód Apple Logu ≥ ~0,86 v kterémkoli kanálu – strop senzoru změřený na Honzových záběrech ~0,88), utopené stíny ve zdroji;
       2 = přepal / utopení ve výsledném filmu */
    if (uZeb > 0.5) { float st = step(7.0, fmod(in.pos.x + in.pos.y, 14.0)), zh, zl;
        if (uZeb < 1.5) { float3 zm = zbT.sample(SM, uv).rgb; zh = clamp(max(zm.r, max(zm.g, zm.b)), 0.0, 1.0); zl = 1.0 - ss(0.035, 0.06, max(col.r, max(col.g, col.b))); }
        else { float lc = luma(c); zh = ss(0.955, 0.985, lc); zl = 1.0 - ss(0.025, 0.045, lc); }
        c = mix(c, float3(1.0, 0.77, 0.24), 0.85 * st * zh); c = mix(c, float3(0.2, 0.45, 1.0), 0.7 * st * zl * (1.0 - zh)); }
    return float4(clamp(c, float3(0.0), float3(1.0)), 1.0);
}

/* zdroj v Display P3 (fotka „blobp3“, hledáček a klip z logu) → stejné kódování sRGB jako dřív, jen barvy mimo Rec.709 zůstanou
   zápornou složkou (textura je float). W[0] < 0,5 = film nemá tabulku se širším vstupem → oříznout na nulu jako dřív */
/* 10bit originál v logu (pole „bloblog“): kód c = (log2(v / 0,18 + 2^-8) + 8) / 14 v Display P3 → světlo → Rec.709 (záporné = mimo gamut)
   → rameno s logaritmickým pokračováním (jako unSh0) → sRGB kódování; W[0] = zachovat záporné složky (je tabulka P3) */
fragment float4 qlogsrc(VO in [[stage_in]], constant float* W [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float3 c = clamp(src.read(uint2(in.pos.xy)).rgb, float3(0.0), float3(1.0));
    float3 d = max(0.18 * (exp2(c * 14.0 - 8.0) - 0.00390625), float3(0.0));
    float3 l = float3(dot(d, float3(1.2248127, -0.2249113, 0.0)), dot(d, float3(-0.0419531, 1.0419921, 0.0)), dot(d, float3(-0.0196087, -0.0786442, 1.0983115)));
    if (W[0] < 0.5) l = max(l, float3(0.0));
    float m = max(l.r, max(l.g, l.b));
    if (m > 0.55) { float n = m > 2.0805 ? 0.985 + 0.05 * log2(m / 2.0805) : 0.55 + 0.45 * (1.0 - exp(-(m - 0.55) / 0.45)); l *= n / m; }
    float3 a = abs(l), e = select(1.055 * pow(a, float3(1.0 / 2.4)) - 0.055, a * 12.92, a <= float3(0.0031308));
    return float4(sign(l) * e, 1.0);
}

fragment float4 qwide(VO in [[stage_in]], constant float* W [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float3 p = clamp(src.read(uint2(in.pos.xy)).rgb, float3(0.0), float3(1.0));
    float3 d = select(pow((p + 0.055) / 1.055, float3(2.4)), p / 12.92, p <= float3(0.04045));
    float3 l = float3(dot(d, float3(1.2248127, -0.2249113, 0.0)), dot(d, float3(-0.0419531, 1.0419921, 0.0)), dot(d, float3(-0.0196087, -0.0786442, 1.0983115)));
    if (W[0] < 0.5) l = max(l, float3(0.0));
    float3 a = abs(l), e = select(1.055 * pow(a, float3(1.0 / 2.4)) - 0.055, a * 12.92, a <= float3(0.0031308));
    return float4(sign(l) * e, 1.0);
}

/* mapa světel (HS): 4×4 vzorky na pixel; zdroj z kamery appky v logu (H[3] = 1) = jas z inverze ramene jako u RAW */
fragment float4 qhi(VO in [[stage_in]], constant float* H [[buffer(0)]], texture2d<float> src [[texture(0)]]) {
    float3 acc = float3(0.0); float ea = 0.0; float2 ts = float2(H[0], H[1]);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        float3 c = src.sample(SM, in.uv + (float2(float(x), float(y)) - 1.5) * 0.25 * ts, level(H[2])).rgb; c = max(c, float3(0.0));
        float v = max(c.r, max(c.g, c.b)) * 0.6 + luma(c) * 0.55;
        float e = ss(0.86, 0.995, v); e *= e;
        if (H[3] > 0.5) { float m = pow(max(max(c.r, max(c.g, c.b)), 0.0), 2.2), fm = min(m, H[3] > 1.5 ? 0.9995 : 0.985); float n = m <= 0.55 ? m : 0.55 - 0.45 * log(max(1.0 - (fm - 0.55) / 0.45, 1e-4));
            if (H[3] > 2.5 && m > 0.985) n = 2.0805 * exp2((m - 0.985) / 0.05); // 10bit log: skutečný jas
            e = n > 2.0 ? clamp((0.25 + log2(n / 2.0) / 3.0) * 1.5, 0.0, 1.0) : 0.0; }
        acc += c * e; ea += e; }
    return float4(acc / 16.0, ea / 16.0);
}

/* Hloubka v nativním editoru (Efekty → Hloubka), průchod PŘED filmem na zdroji (sRGB → lineárně → zpět):
   B[0] režim (1 bokeh, 2 mlha, 4 mapa), B[1] rovina ostření (hloubka 0 dál … 1 blíž), B[2] clona (kotouček = |d − ostření| · B[2] · 5 % výšky),
   B[3] sklo (0 kruh, 1 Helios, 2 anamorf), B[4] šířka, B[5] výška (px), B[6] síla mlhy.
   Bokeh = „scatter as gather“: každý vzorek okolí přispěje jen tam, kam sahá jeho vlastní kotouček (ve tvaru skla) → ostré popředí
   zakryje rozmazané pozadí, rozostřené popředí přeteče přes ostré okraje, bodová světla se rozlijí do koleček. Váha 1 / plocha kotoučku
   (energie zachovaná), jasná místa v tmavém okolí dostanou energii navíc (8bit světlo je ořezané). */
fragment float4 qbokeh(VO in [[stage_in]], constant float* B [[buffer(0)]], texture2d<float> src [[texture(0)]], texture2d<float> dep [[texture(1)]]) {
    float2 uv = in.uv;
    float W = B[4], H = B[5];
    float4 c0 = src.sample(SM, uv, level(0.0));
    float d = dep.sample(S0, uv).r;
    int mode = int(B[0] + 0.5);
    if (mode == 4) return float4(float3(d), 1.0);
    float3 lin0 = pow(max(c0.rgb, float3(0.0)), float3(2.2));
    if (mode == 2) {
        float fg = pow(clamp((B[1] - d) / max(B[1], 0.05), 0.0, 1.0), 1.15) * B[6];
        float3 l = mix(lin0, float3(0.74, 0.76, 0.8) * 0.85, fg);
        return float4(pow(max(l, float3(0.0)), float3(1.0 / 2.2)), 1.0);
    }
    float focus = B[1], amt = B[2], lens = B[3], kpx = 0.05 * H;
    float2 px = float2(1.0 / W, 1.0 / H);
    float cOwn = min(abs(d - focus) * amt, 1.3) * kpx;
    /* nejbližší popředí v okolí (jeho kotouček může sahat sem) */
    float cF = min(max(1.0 - focus, 0.0) * amt, 1.3) * kpx, dm = d;
    for (int i = 0; i < 12; i++) { float a = float(i) * 2.39996, rr = sqrt((float(i) + 0.5) / 12.0);
        dm = max(dm, dep.sample(S0, uv + float2(cos(a), sin(a)) * rr * cF * px).r); }
    float R = max(cOwn, min(max(dm - focus, 0.0) * amt, 1.3) * kpx);
    if (R < 0.5) return c0;
    const int N = 120;
    float lod = max(0.0, log2(R * 1.8 / sqrt(float(N))));
    float ar = W / H;
    float2 fq = (uv - 0.5) * float2(ar, 1.0);
    float rdn = length(fq) / length(float2(ar, 1.0) * 0.5);
    float2 rh = rdn > 0.001 ? normalize(fq) : float2(1.0, 0.0), th = float2(-rh.y, rh.x);
    float hk = lens > 0.5 && lens < 1.5 ? ss(0.12, 0.95, rdn) : (lens < 0.5 ? ss(0.35, 1.0, rdn) * 0.3 : 0.0); // Helios silné kočičí oko, kruh jen lehce u rohů
    float jit = fract(sin(dot(in.pos.xy, float2(12.9898, 78.233))) * 43758.5453) * 6.2832;
    float3 acc = float3(0.0); float ws = 0.0;
    { float w = 1.0 / max(cOwn * cOwn, 0.25); acc += lin0 * w; ws += w; } // vlastní pixel
    for (int i = 0; i < N; i++) {
        float fi = float(i), rr = sqrt((fi + 0.5) / float(N)), a = fi * 2.39996 + jit;
        float2 o = float2(cos(a), sin(a)) * rr * R;            // posun vzorku v px
        float2 sp = uv + o * px;
        float sd = dep.sample(S0, sp).r;
        float cs = min(abs(sd - focus) * amt, 1.3) * kpx;
        float2 dv = -o / max(cs, 0.5);                          // tento pixel vůči středu kotoučku vzorku (1 = okraj)
        float sh;
        if (lens > 1.5) sh = length(float2(dv.x * 1.6, dv.y / 1.12)); // anamorf: svislý ovál
        else {
            float2 lp = float2(dot(dv, rh), dot(dv, th));
            lp.y /= 1.0 + (lens > 0.5 ? 0.7 : 0.15) * hk;       // Helios: protažené po kružnici kolem středu → víření
            sh = max(length(lp), length(lp + float2(0.95 * hk, 0.0))); // průnik s vinětací objímky = kočičí oko
        }
        float cov = ss(1.06, 0.94, sh);
        if (cov <= 0.0) continue;
        if (lens > 0.5 && lens < 1.5) cov *= 0.7 + 0.6 * min(dot(dv, dv), 1.0); // Helios: světlejší okraj koleček
        float3 sc = src.sample(SM, sp, level(lod)).rgb;
        float3 sl = pow(max(sc, float3(0.0)), float3(2.2));
        float mx = max(sc.r, max(sc.g, sc.b));
        float sur = luma(pow(max(src.sample(SM, sp, level(lod + 4.0)).rgb, float3(0.0)), float3(2.2)));
        float boost = 1.0 + 9.0 * sq(ss(0.8, 1.0, mx)) * (1.0 - ss(0.1, 0.42, sur));
        float w = cov / max(cs * cs, 0.25);
        acc += sl * boost * w; ws += w;
    }
    float3 bc = acc / max(ws, 1e-6);
    float3 l = mix(lin0, bc, ss(0.5, 1.6, R));
    return float4(pow(max(l, float3(0.0)), float3(1.0 / 2.2)), 1.0);
}
