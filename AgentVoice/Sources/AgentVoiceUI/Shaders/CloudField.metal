// NUAGE PROCÉDURAL — la matière qui passe devant le portrait de l'agent.
//
// POURQUOI UN SHADER, ET PAS DES FORMES SwiftUI.
//
// La version précédente dessinait un rectangle surmonté de cinq ellipses, floutait le
// tout et faisait pivoter l'ensemble. Trois défauts en découlaient STRUCTURELLEMENT, et
// aucun réglage n'y pouvait rien :
//
//   1. une ellipse floutée reste une ellipse — on lisait les bosses une par une, des
//      formes qu'aucun ciel ne produit ;
//   2. un `rotationEffect` sur le masque entier fait basculer toutes les parties du
//      nuage EN MÊME TEMPS, comme une balançoire. Rien dans la nature ne bouge d'un
//      bloc : c'est le cisaillement entre strates qui fait lire « du vrai mouvement » ;
//   3. un remplissage uni n'a pas d'intérieur — il n'y a rien à regarder dedans.
//
// CE QUE FAIT LA RÉFÉRENCE : un
// champ de traînées DIAGONALES, très douces, qui tournent lentement et se déforment en
// glissant ; aucune limite franche nulle part ; des stries fines à l'intérieur.
//
// C'est exactement ce que produit un fBm à DOMAINE DÉFORMÉ, et rien d'autre ne le
// produit : on évalue le bruit non pas en `p`, mais en `p + bruit(p + bruit(p))`. Cette
// récursion transforme des taches molles en filaments qui s'enroulent — c'est la seule
// technique qui sépare « des ronds flous » de « un nuage ».
//
// Chaque octave dérive en outre à sa propre vitesse ET sous son propre cap : les strates
// se cisaillent au lieu de défiler ensemble. C'est là que se joue la fluidité perçue.

#include <metal_stdlib>
using namespace metal;

namespace cloudfield {

/// Hachage sans sinus, et surtout SANS GRAND MULTIPLICATEUR AVANT LE `fract`.
///
/// La version précédente faisait `fract(p * 123.34)`. Ça marche tant que `p` est petit,
/// et ça se dégrade silencieusement ensuite : l'horloge entre dans le domaine, donc les
/// coordonnées grandissent avec le temps ; multipliées par 123 puis par la fréquence de
/// l'octave la plus fine, elles atteignaient quelques centaines de milliers, où le pas
/// représentable du Float32 dépasse le centième. Le `fract` ne rendait alors plus qu'une
/// poignée de valeurs distinctes — le bruit se quantifiait, le nuage devenait blocheux
/// **d'autant plus que l'appel durait**. Un défaut invisible en test court.
///
/// Ici les entrées sont multipliées par 0,1031, donc réduites avant d'être repliées : les
/// points entiers voisins restent séparés de 0,1031, très au-dessus du pas représentable
/// même à dix mille. (Hachage de Dave Hoskins.)
inline float hash21(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

/// Bruit de valeur à interpolation QUINTIQUE.
///
/// L'interpolation d'Hermite habituelle (`f*f*(3-2f)`) n'est continue qu'en dérivée
/// première : sa dérivée seconde saute aux frontières de cellule, ce qui se voit en
/// mouvement sous forme de micro-à-coups quand une structure traverse la grille. La
/// quintique de Perlin est C², et c'est précisément la douceur demandée ici.
inline float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(hash21(i),                    hash21(i + float2(1.0, 0.0)), u.x),
               mix(hash21(i + float2(0.0, 1.0)), hash21(i + float2(1.0, 1.0)), u.x), u.y);
}

inline float2x2 rot(float a) {
    float c = cos(a), s = sin(a);
    return float2x2(c, -s, s, c);
}

/// fBm dont chaque octave a SON cap et SA vitesse. Deux strates ne sont jamais en phase,
/// donc la figure d'ensemble ne se répète pas et rien ne se déplace « d'un bloc ».
/// Le facteur de fréquence est 2,02 et non 2 : à 2 exact, les grilles des octaves se
/// superposent et laissent apparaître un quadrillage dans les zones de faible contraste.
inline float fbm(float2 p, float time, int octaves) {
    float sum = 0.0, amp = 0.5, freq = 1.0;
    for (int i = 0; i < octaves; ++i) {
        float k = float(i);
        float2 q = rot(0.37 * k) * (p * freq);
        // ÉVOLUTION INTERNE — la déformation propre de chaque strate. Elle reste plus
        // LENTE que la dérive d'ensemble ajoutée dans le fragment, et c'est le rapport
        // entre les deux qui fait lire « un nuage qui passe » plutôt que « une matière
        // qui bout » : dans le ciel, une masse se déplace bien plus vite qu'elle ne
        // change de forme. Les deux allaient au même rythme, et lent : le nuage se
        // déformait sur place sans aller nulle part.
        // Écarts entre strates resserrés (0,070+0,048k → 0,050+0,032k). Le cisaillement
        // est ce qui empêche le nuage de bouger d'un bloc, mais poussé trop loin il fait
        // glisser les couches l'une sur l'autre assez vite pour qu'on voie le frottement.
        q += float2(time * (0.050 + 0.032 * k), time * (-0.022 + 0.015 * k));
        sum += amp * vnoise(q);
        amp *= 0.5;
        freq *= 2.02;
    }
    return sum;
}

}   // namespace cloudfield

/// Densité du nuage, appliquée en `colorEffect` sur un disque déjà rempli du dégradé de
/// la nappe : on ne fait que moduler son alpha. La couleur reste donc décidée côté
/// SwiftUI, où vit la palette.
///
/// - `size`     : diamètre du disque en points (le champ est normalisé dessus, donc une
///                orbe de 78 pt et une de 168 pt montrent le MÊME nuage, pas le même
///                nuage à deux échelles de détail).
/// - `time`     : horloge en secondes, déjà repliée côté Swift (cf. AgentOrb).
/// - `level`    : 0…1, amplitude de la voix. N'agit que sur l'AMPLITUDE de la
///                déformation et la hauteur de la nappe — jamais sur les fréquences ni
///                les phases, qui feraient sauter le nuage à chaque syllabe.
/// - `horizon`  : hauteur de la nappe, 0 (haut du disque) à 1 (bas). C'est le réglage de
///                couverture : plus il est haut, moins le nuage empiète.
/// - `softness` : largeur du fondu de la frontière.
/// - `agentVoice` : 0…1, **la voix de l'AGENT seule**. Distinct de `level`, qui vaut
///                l'amplitude de quiconque parle. C'est ce qui permet au nuage de faire
///                la différence entre « il répond » et « je parle » — différence que
///                l'orbe marque partout ailleurs (anneaux, posture) et que la matière
///                ignorait.
[[ stitchable ]] half4 cloudField(float2 pos, half4 color,
                                  float2 size, float time,
                                  float level, float horizon, float softness,
                                  float agentVoice) {
    float2 uv = pos / size.y;
    float2 p = uv - 0.5;

    // ANISOTROPIE. En écrasant l'axe vertical du domaine, une cellule de bruit ronde
    // devient une traînée couchée : c'est ce qui donne des BANDES et non des boules.
    p.y *= 2.9;
    // Rotation lente de tout le champ — c'est elle qu'on voit dans la référence, la
    // diagonale qui bascule d'un bout à l'autre du plan sur plusieurs secondes.
    // Rotation ADOUCIE (0,095 → 0,060). C'est elle qui donnait au déplacement son
    // côté heurté : une rotation fait décrire à chaque point un ARC, donc sa direction
    // change en permanence, et deux points éloignés vont vers des caps différents. La
    // dérive, elle, est une translation — tout le champ va au même endroit à la même
    // vitesse. C'est ce qui se lit comme « fluide ». On garde juste assez de rotation pour
    // que la diagonale bascule sur la durée d'un appel.
    p = cloudfield::rot(0.060 * time) * p;
    p *= 2.3;

    // DÉRIVE D'ENSEMBLE — ce qui manquait, et c'est la raison pour laquelle la refonte
    // « ne changeait rien » à l'œil.
    //
    // Le champ n'avait pas de translation propre : il ne bougeait que par l'évolution
    // interne de ses octaves, à 0,042 unité par seconde dans un domaine large de 2,3 sur
    // le diamètre. Une structure mettait donc **environ 55 secondes** à traverser
    // l'orbe — sur les trois secondes qu'on passe à la regarder, c'est une image fixe.
    // Tout le travail sur la forme et la texture était invisible faute de déplacement.
    //
    // 0,30 unité/s ramène la traversée de ~55 s à ~8 s : assez pour qu'on voie passer le
    // nuage en un coup d'œil, assez lent pour que ça reste un ciel et non un défilement.
    // Réglé À LA MESURE, pas à l'estime — cf. l'écart image à image relevé sur la
    // référence (21 niveaux/255 sur 2 s) contre 1,7 pour la version d'origine. La
    // composante verticale est minime — un front atmosphérique glisse à l'horizontale ;
    // la faire descendre donnerait l'impression que l'orbe se vide.
    p += float2(time * 0.26, time * 0.017);

    // DÉFORMATION DU DOMAINE, deux passes. La première tord la grille, la seconde tord
    // le résultat de la première : c'est cette récursion qui produit les enroulements.
    // La voix ne BRASSE presque plus la matière (0,50 et 0,45 → 0,20 et 0,16). Augmenter
    // la déformation du domaine avec le niveau ajoutait de la turbulence à petite échelle,
    // et la turbulence est exactement le contraire d'une vague : ça bouge partout sans que
    // rien n'avance. L'énergie de la parole passe désormais dans la houle plus bas, où elle
    // produit un mouvement d'ensemble au lieu d'un frémissement.
    float warp = 0.9 + 0.20 * level + 0.16 * agentVoice;
    float2 w1 = float2(cloudfield::fbm(p + float2(0.0, 1.7), time, 3),
                       cloudfield::fbm(p + float2(5.2, 9.1), time, 3));
    float2 w2 = float2(cloudfield::fbm(p + 2.4 * w1 + float2(1.7, 8.3), time * 1.27, 3),
                       cloudfield::fbm(p + 2.4 * w1 + float2(8.3, 2.8), time * 1.27, 3));
    float d = cloudfield::fbm(p + warp * 2.2 * w2, time, 5);

    // PAS DE MISE EN CONTRASTE DU CHAMP — et c'est un choix, pas un oubli.
    //
    // Une version l'écartait autour de sa moyenne (`d = 0.5 + (d - 0.5) * 1.7`) pour lui
    // donner plus d'autorité sur la position de la frontière. Ça marchait, et c'était le
    // problème : le nuage cessait d'être UNE NAPPE pour devenir des paquets épars, chacun
    // avec son bord. Un stratus est une couche continue ; ce qui varie, c'est son
    // épaisseur et sa limite, pas son existence par morceaux.
    //
    // Le fBm brut a un écart-type d'environ 0,12 autour de 0,5 : ses valeurs se serrent,
    // et cette timidité est exactement ce qui fait la continuité de la nappe.

    // HAUTEUR DE LA NAPPE. Le terme `lift` pousse la densité vers le bas du disque ; la
    // frontière tombe là où il compense `d`. Elle ondule donc de l'amplitude même du
    // bruit, ce qui la rend irrégulière SANS qu'on ait à dessiner d'irrégularité.
    //
    // La marée (0,31 Hz) et la voix relèvent la nappe de quelques centièmes de diamètre.
    // Elles ne touchent qu'à `horizon` : la structure du nuage ne change pas quand on
    // parle, elle monte — comme une brume qui gagne, pas comme une image qui se recalcule.
    // LA PENTE EST CE QUI TIENT LA NAPPE ENSEMBLE. À 2,15, le terme vertical domine le
    // bruit : la frontière est placée à ~84 % par la HAUTEUR et à ~16 % par le nuage.
    // Formulé comme un défaut, ça sonne mal — c'est en réalité la définition d'une
    // couche : quelque chose qui a une altitude, et dont la limite ondule autour.
    //
    // Elle est passée à 1,30 le temps d'une version, pour rendre au bruit son autorité et
    // amplifier le mouvement. Le mouvement a bien augmenté, et la nappe s'est disloquée en
    // masses séparées. Retour à 2,15 : on récupère l'objet UNIFORME.
    //
    // Le mouvement, lui, ne se paie pas ici. Il vient de la dérive d'ensemble ajoutée
    // plus haut, qui déplace le champ SANS toucher à la façon dont il est seuillé — la
    // nappe reste une nappe, elle passe simplement devant.
    float h = horizon - 0.035 * sin(time * 0.31) - 0.06 * level;

    // LA HOULE — ce que devient la parole, et ce qui remplace les panaches.
    //
    // Les panaches étaient des langues de nuage qui montaient là où un champ de bruit était
    // dense. Le geste était juste — quelque chose qui émet — mais la matière était fausse :
    // du BRUIT, donc une forme qui change en même temps qu'elle se déplace. On voyait
    // beaucoup d'agitation et aucun mouvement d'ensemble.
    //
    // Une vague est l'inverse exact : une forme qui ne change pas et qui SE PROPAGE. C'est
    // deux sinusoïdes, et c'est tout — lisse par construction, à toutes les dérivées, ce
    // qu'aucun bruit ne peut offrir.
    //
    // Deux composantes, dans un rapport de fréquence NON ENTIER (0,41) : une houle courte
    // qui traverse le disque, et une longue lame de fond dessous. À rapport entier elles se
    // remettraient en phase à intervalle fixe et l'on verrait la boucle.
    //
    // Construite sur `uv` : ni anisotropie ni rotation, donc la houle avance
    // horizontalement à l'écran. La longueur d'onde et la vitesse sont FIXES — seule
    // l'amplitude suit la voix. Faire varier la fréquence déplacerait la phase, et la
    // vague sauterait à chaque syllabe (c'est la même raison qui a imposé `CloudClock`).
    float wx = (uv.x - 0.5) * 7.4;
    float swell = sin(wx - time * 1.05) * 0.62
                + sin(wx * 0.41 - time * 0.63 + 2.2) * 0.38;

    // La houle de l'agent porte plus loin que la mienne — c'est ce qui reste de la
    // distinction entre les deux tours de parole, désormais dite en amplitude plutôt qu'en
    // nature du mouvement.
    float amp = clamp(level * 0.75 + agentVoice * 0.45, 0.0, 1.0);
    h -= amp * 0.085 * swell;
    float lift = (uv.y - h) * 2.15;
    float a = smoothstep(0.5, 0.5 + softness, d + lift);

    // ÉPAISSEUR — ce qui rend le mouvement visible SANS toucher à la forme.
    //
    // Il y a là une tension qu'il faut nommer, parce qu'elle a coûté deux itérations.
    // Avec une pente raide, la frontière est décidée par la hauteur : déplacer le champ
    // ne la déplace presque pas, et le nuage paraît figé. La version précédente a résolu
    // ça en aplatissant la pente — le mouvement est devenu franc, et la nappe s'est
    // disloquée. **Les deux réglages étaient le même bouton**, et il n'a pas de bon cran.
    //
    // Il y avait un second bouton, inexploité : à l'intérieur de la nappe, `a` saturait à
    // 1 partout. Un aplat blanc immobile — même en glissant, il ne montre rien, faute de
    // détail à suivre. C'est là que se logeait le mouvement manquant.
    //
    // Cette couche module donc l'ÉPAISSEUR de la nappe, à basse fréquence : des zones plus
    // denses et plus claires qui dérivent au sein d'une couche dont l'altitude, elle, ne
    // bouge pas. C'est exactement ce que fait un stratus — la couche reste, la matière
    // circule dedans. Basse fréquence et amplitude bornée : plus contrasté, on retomberait
    // sur les paquets épars qu'on vient d'écarter.
    //
    // Plancher à 0,50. Il est descendu à 0,30 le temps d'un essai, pour élargir la plage
    // parcourue par l'alpha : le mouvement a DIMINUÉ. Contre-intuitif jusqu'à ce qu'on
    // écrive l'expression — l'écart perçu entre deux images vaut Δalpha × contraste(nuage,
    // ciel), et amincir la nappe fait chuter le second terme bien plus vite que le premier
    // ne monte. On ne gagne pas de mouvement en effaçant ce qui doit bouger.
    float bodyN = cloudfield::fbm(p * 1.35 + float2(time * 0.10, 1.3), time, 4);
    a *= mix(0.50, 1.06, smoothstep(0.32, 0.70, bodyN));

    // STRIES. Une octave haute, fortement couchée, qui module l'opacité sans jamais
    // percer la nappe : elle donne la texture filandreuse qu'on voit dans un vrai
    // stratus. Resserrée à ±12 % (elle allait de 0,80 à 1,16) : à pleine amplitude elle
    // découpait des filaments nets, et le nuage se lisait comme une photographie de
    // cirrus plutôt que comme une brume. La texture doit se deviner, pas se détailler.
    float2 sp = cloudfield::rot(0.42) * (p * float2(1.0, 0.55) * 5.5);
    float veins = cloudfield::fbm(sp + float2(time * 0.06, 0.0), time * 0.5, 3);
    a *= mix(0.88, 1.10, veins);

    // GRAIN FIXE, ~1 %. Une nappe aussi douce sur un écran OLED fait apparaître des
    // bandes de quantification ; un bruit statique les casse. Statique et non animé :
    // un grain qui change à chaque image scintille, et c'est la première chose que l'œil
    // attrape sur une surface par ailleurs immobile.
    a += (cloudfield::hash21(pos) - 0.5) * 0.014;

    a = clamp(a, 0.0, 1.0);
    return color * half(a);
}


/// AURA — de la fumée colorée DERRIÈRE un portrait affiché en entier.
///
/// Fonction distincte de `cloudField`, et c'est délibéré. On aurait pu réutiliser l'autre
/// en neutralisant son biais vertical, mais ce biais n'est pas un réglage : c'est ce qui
/// fait de `cloudField` une NAPPE — une couche qui a une altitude et une frontière. Une
/// aura n'a ni l'une ni l'autre ; elle entoure. Deux objets différents, deux fonctions,
/// plutôt qu'une fonction à deux modes dont chaque ligne aurait ensuite à se demander
/// lequel s'applique.
///
/// - `inner`  : rayon, en fraction du demi-cadre, sous lequel on ne dessine rien — c'est le
///              disque qu'occupe le portrait. La fumée ne commence qu'après lui.
/// - `agentVoice` / `userVoice` : les deux voix, SÉPARÉES. Leur somme vaut le niveau ; ce
///              qui les distingue est la PORTÉE et la CADENCE de l'onde qu'elles lèvent —
///              les deux rayonnent vers l'extérieur, seul le rythme diffère (cf. plus bas).
/// - `coreCol` / `edgeCol` : les deux bouts de la rampe de densité. La fumée n'a plus une
///              teinte à opacité variable mais une COULEUR qui varie avec son épaisseur.
[[ stitchable ]] half4 smokeAura(float2 pos, half4 color,
                                 float2 size, float time,
                                 float agentVoice, float userVoice, float inner,
                                 half4 coreCol, half4 edgeCol) {
    float2 uv = pos / size.y;
    float2 c = uv - 0.5;
    float r = length(c) * 2.0;          // 0 au centre, 1 au bord du cadre

    // BANDE UTILE. Le portrait mange le centre ; au-delà, la fumée s'éteint avant le bord
    // du cadre — sinon elle s'y couperait net, et une fumée à bord franc n'est pas de la
    // fumée. Les deux fondus sont larges pour que la limite ne se voie jamais.
    //
    // LA PORTÉE RESPIRE, ET ELLE RESPIRE MÊME DANS LE SILENCE.
    //
    // Elle ne dépendait que de la voix : à l'écoute ou pendant que l'agent réfléchit —
    // c'est-à-dire pendant l'essentiel d'un appel — le halo gardait un rayon strictement
    // constant. Restait la seule dérive du champ, si lente qu'elle ne se voyait pas. Le
    // moment où personne ne parle est justement celui où l'orbe doit dire qu'il se passe
    // quelque chose : c'est le seul élément vivant de l'écran.
    //
    // La respiration (0,37 Hz, ~17 s de cycle) est donc INDÉPENDANTE de la voix, qui ne
    // fait que s'y ajouter. Le rayon n'entre dans aucune phase : le faire varier ne peut
    // rien faire sauter, contrairement à ce qui régit le nuage.
    // La part que prend la voix dans la portée a été RÉDUITE (0,11 → 0,06) : gonfler
    // l'anneau était toute la réponse à la parole, et un anneau qui gonfle est un ballon,
    // pas un effet. L'essentiel passe désormais dans l'onde plus bas.
    // RESPIRATION AMPLIFIÉE (0,05 → 0,09), deux périodes au lieu d'une, et accélérée
    // (0,37/0,61 Hz → 0,52/0,86) : un cycle de dix-sept secondes passait pour un halo fixe.
    //
    // À l'écoute, c'est le SEUL mouvement d'ensemble du halo : la voix est à zéro, la
    // dérive interne est lente par construction. Un seul sinus à 0,37 Hz donnait un
    // gonflement régulier, prévisible — donc ignoré au bout de deux cycles. Deux périodes
    // dans un rapport non entier ne se remettent jamais en phase : le halo respire sans
    // qu'on puisse anticiper l'ampleur du souffle suivant, ce qui est exactement ce qui
    // sépare « vivant » de « animé ».
    float breath = 0.5 + 0.32 * sin(time * 0.52) + 0.18 * sin(time * 0.86 + 1.3);
    // MA VOIX PORTE DEUX FOIS PLUS LOIN QUE LA SIENNE (0,18 contre 0,07), et ce
    // déséquilibre est le but. Le halo est devenu le SEUL témoin de ma parole : le
    // portrait ne réagit plus qu'à celle de l'agent, les anneaux non plus. Ce qu'il
    // perdait en partage, il devait le regagner en amplitude, sans quoi on ne saurait
    // plus si le micro entend.
    // DEUX RÉGLAGES, ET NON UN — c'est ce qui débloque l'écart entre le silence et la voix.
    //
    // L'extinction s'écrivait `smoothstep(outer, 1.0, r)` : sa FIN était clouée au bord du
    // cadre. Monter `outer` rapprochait donc les deux bornes au lieu d'éloigner la
    // seconde — le halo ne grandissait pas, il DURCISSAIT. Tous les réglages de portée
    // tentés jusqu'ici se heurtaient à ça sans que ça se voie.
    //
    // Le fondu a maintenant sa propre LARGEUR, et c'est elle qui s'ouvre avec la voix. Le
    // halo passe d'un col serré (0,50 → 0,70 du demi-cadre) à une floraison qui va jusqu'au
    // bord (0,68 → 1,00). Rapporté au portrait, et le cadre ayant été élargi à 2,1 : il
    // déborde de 0,29 diamètre au silence, de 0,55 quand je parle — presque le double.
    // LARGEUR DE FONDU RESSERRÉE (0,12 → 0,05 sur la voix), et portée légèrement rentrée.
    //
    // C'est ici qu'était le halo trop léger, pas dans l'opacité. Élargir le fondu avec la
    // voix étalait la MÊME encre sur plus de surface : par construction, moins dense
    // partout. Pire, la zone pleine — entre la fin de la montée et le début de la
    // descente — se réduisait à une bande étroite, tout le reste vivant dans la queue.
    // On obtenait beaucoup de surface et presque pas de matière.
    //
    // Le fondu ne s'ouvre donc plus qu'à peine, et la portée maximale rentre de 1,00 à
    // 0,95 du demi-cadre. La floraison reste franche ; ce qu'elle perd en étendue, elle le
    // regagne en présence.
    // « QUELQU'UN PARLE », sans dire qui — cinq réglages plus bas en dépendent, et aucun
    // n'a de raison de distinguer les deux voix : ce qui change de registre, c'est le halo
    // lui-même, pas son propriétaire.
    float voice = clamp(agentVoice + userVoice, 0.0, 1.0);
    float o = 0.50 + 0.05 * breath + 0.06 * agentVoice + 0.14 * userVoice;
    float fadeW = 0.20 + 0.05 * voice;
    float ring = smoothstep(inner, inner + 0.09, r)
               * (1.0 - smoothstep(o, min(1.0, o + fadeW), r));
    if (ring <= 0.002) { return half4(0.0h); }

    // Domaine ISOTROPE, contrairement au nuage : pas d'écrasement vertical, donc des
    // volutes plutôt que des traînées couchées. Une fumée qui monte n'a pas de strates.
    // Dérive RELEVÉE (0,085 → 0,24 ; rotation 0,05 → 0,075). Aux anciennes valeurs et à la
    // cadence de repos, une volute mettait une minute et demie à traverser le halo : au
    // regard, un halo fixe. C'est exactement le piège déjà rencontré sur le nuage — une
    // matière qui bouge trop lentement ne se lit pas comme lente, elle se lit comme morte.
    float2 p = c * 4.6;
    p = cloudfield::rot(0.11 * time) * p;
        // DÉRIVE PRESQUE DOUBLÉE (0,31 → 0,55 ; rotation 0,075 → 0,11).
    //
    // Le halo bougeait, et personne ne le voyait — le même piège que le nuage, deux fois
    // de suite, et pour la même raison arithmétique : dans un domaine large de 4,6 sur le
    // cadre, et à la cadence de repos de l'horloge (0,55), une volute mettait près de
    // trente secondes à le traverser. On ne regarde pas une orbe trente secondes. À 0,55
    // la traversée tombe sous les dix secondes : le mouvement se voit d'un coup d'œil,
    // sans que la fumée se mette à courir.
    p += float2(time * 0.55, -time * 0.33);     // elle dérive ET s'élève

    float2 w = float2(cloudfield::fbm(p + float2(0.0, 1.7), time, 3),
                      cloudfield::fbm(p + float2(5.2, 9.1), time, 3));
    // LE BRASSAGE NE DÉPEND PLUS DE LA VOIX — et c'est ici qu'était « des points qui
    // apparaissent au hasard ».
    //
    // L'amplitude de la déformation valait `1.6 + 0.45·agent + 2.1·moi` : à pleine voix,
    // le champ était tordu plus de DEUX FOIS plus fort qu'au silence. Ce n'est pas un
    // dosage, c'est une autre figure — les volutes ne s'intensifient pas, elles se
    // recomposent ailleurs. Et comme le niveau saute à chaque syllabe, la recomposition
    // avait lieu plusieurs fois par seconde : d'où des paquets qui naissent et meurent à
    // des endroits sans rapport les uns avec les autres, au lieu d'un halo qui réagit.
    //
    // On avait pourtant déjà écrit, deux paragraphes plus bas, qu'il ne fallait pas
    // toucher aux FRÉQUENCES pour cette raison exacte. La règle valait aussi pour
    // l'amplitude du domaine : elle déplace la matière, pas seulement son relief.
    //
    // La déformation est donc CONSTANTE. Ce que la voix faisait ici — de l'agitation —
    // est repris plus bas par l'onde, qui elle est cohérente et va quelque part.
    float d = cloudfield::fbm(p + 1.6 * w, time, 4);

    // SOCLE + VOLUTES, et non un simple seuil.
    //
    // Au seuil seul, le bruit ne dépassait la barre que par endroits : on obtenait deux ou
    // trois paquets isolés autour du portrait, qui se lisaient comme des taches et non
    // comme de la fumée. Une fumée est CONTINUE — ce qui varie est son épaisseur, pas son
    // existence, exactement comme pour la nappe du nuage.
    //
    // Le socle (0,24) garantit donc un halo partout, et le seuil ne fait plus que poser
    // les volutes par-dessus. Le seuil bas et le fondu large les gardent diffuses.
    // SOCLE RELEVÉ DE 0,24 À 0,45, et c'est une conséquence directe de la rampe de couleur
    // ajoutée plus bas.
    //
    // L'épaisseur était dite par l'opacité SEULE. En la faisant dire aussi par la teinte,
    // sans rien retirer à l'opacité, on a doublé le contraste : le halo s'est cassé en
    // paquets violets nettement découpés — l'inverse de l'élégance recherchée. Deux canaux
    // pour une même information doivent chacun en porter la moitié, et l'opacité en porte
    // désormais la plus petite : c'est la teinte qui dit l'épaisseur, l'opacité ne fait
    // plus que fondre le halo dans le fond.
    float body = smoothstep(0.33, 0.78, d);
    // Plancher relevé (0,55 → 0,70) : la nappe de fumée est plus PLEINE, et son épaisseur
    // varie moins. Relever le plancher réduit le contraste interne, donc éloigne du défaut
    // de paquets découpés qu'on a déjà connu — densifier et unifier vont ici dans le même
    // sens.
    //
    // ET LE RELIEF S'EFFACE ENCORE QUAND UNE VOIX MONTE. Au repos, la fumée doit être une
    // matière : elle a des épaisseurs, on la regarde. Dès que quelqu'un parle, elle devient
    // un INSTRUMENT DE MESURE — et un instrument est régulier. Deux registres, un seul
    // réglage : la part du bruit dans la densité tombe de 0,30 à 0,12, le reste étant un
    // socle uniforme sur lequel l'onde peut se lire sans concurrence.
    float a = (0.70 + 0.30 * body * (1.0 - 0.60 * voice)) * ring;

    // ONDE — LES DEUX VOIX RAYONNENT, DU CENTRE VERS L'EXTÉRIEUR.
    //
    // Elles allaient en sens opposés : sortante quand l'agent parle, RENTRANTE quand je
    // parle, l'idée étant que « ce qui sort rayonne, ce qui entre converge ». L'image est
    // jolie et elle est fausse ici : ce qu'on regarde n'est pas le trajet du son vers un
    // micro, c'est une VOIX. Une voix rayonne, toujours, quel que soit celui qui la porte.
    // Des fronts qui se referment sur le portrait pendant que je parle se lisent comme une
    // aspiration — quelque chose qui absorbe, pas quelque chose qui s'exprime.
    //
    // Le sens n'a de toute façon plus à distinguer les tours de parole : la COULEUR le fait
    // désormais seule et sans ambiguïté — indigo quand la parole est à moi, ambre quand
    // elle est à lui. Deux canaux pour la même information, dont l'un était contre-intuitif.
    //
    // DEUX ONDES QUAND MÊME, ET NON UNE SEULE À AMPLITUDE COMBINÉE. Elles ne courent plus à
    // la même vitesse : la mienne est plus lente et plus ample — une houle —, la sienne plus
    // rapide et plus serrée. C'est le rythme, et non plus le sens, qui donne à chaque tour
    // de parole sa signature. Et comme seule l'AMPLITUDE bascule d'une à l'autre, la phase
    // ne saute jamais au moment précis où la parole change de camp.
    //
    // FRONTS PLUS NETS À LA VOIX. Le rayon est perturbé par le bruit avant d'entrer dans la
    // phase — sans ça les fronts seraient des cercles parfaits, un radar et pas de la fumée.
    // Mais cette même irrégularité brouillait l'onde exactement quand elle a quelque chose à
    // dire : elle recule donc des trois quarts dès qu'une voix monte. Au repos, de la fumée ;
    // à la voix, un système de voix.
    //
    // 32 et non 26 : à 26, moins d'un front tenait dans la bande visible du halo, donc
    // l'onde se lisait comme une pulsation d'ensemble plutôt que comme quelque chose qui se
    // propage. Il en faut plus d'un à l'écran pour qu'on voie l'un chasser l'autre.
    float rr = (r + 0.055 * (1.0 - 0.75 * voice) * (d - 0.5)) * 32.0;
    // Ma voix reste pondérée 1,7× : le halo est son SEUL témoin depuis que le portrait et
    // les anneaux appartiennent à l'agent. Chez lui, ils racontent déjà l'essentiel.
    float wave = sin(rr - time * 3.4) * agentVoice          // lui : serré, rapide
               + sin(rr - time * 2.2) * userVoice * 1.7;    // moi : ample, lent
    // L'onde monte en autorité avec la voix, et c'est la contrepartie exacte du relief qui
    // s'efface au-dessus : ce que la matière perd en épaisseur, l'onde le prend.
    a *= 1.0 + (0.30 + 0.22 * voice) * wave;

    // LA FUMÉE SE DILUE QUAND QUELQU'UN PARLE — et c'est une rupture, pas un dosage.
    //
    // Jusqu'ici la parole ne faisait qu'AJOUTER : le halo s'étendait, ondulait, brassait
    // plus fort. Beaucoup de plus, jamais d'autre — donc un continuum, où l'œil doit
    // comparer avec l'instant d'avant pour savoir s'il se passe quelque chose.
    //
    // En perdant sa densité pendant qu'elle gagne en portée, elle CHANGE DE REGISTRE :
    // ramassée et opaque au repos, large et ténue dès qu'une voix la traverse. C'est ce
    // que fait une fumée réelle — se disperser, c'est s'étendre ET s'éclaircir, l'énergie
    // ne se crée pas. Le modèle physique et l'effet recherché disent ici la même chose.
    //
    // 0,38 et pas davantage : la dilution est PAYÉE par la portée juste au-dessus (0,18 →
    // 0,24 sur ma voix). Sans cette contrepartie on n'aurait pas une rupture mais une
    // extinction — et le halo est le seul témoin de ma parole depuis que le portrait et
    // les anneaux appartiennent à l'agent.
    // (`voice` est calculé plus haut, avant le brassage — il y sert désormais aussi.)
    // 0,30 et non 0,38 : la dilution jouait CONTRE l'élargissement au point de l'annuler.
    // Plus large fois plus pâle donnait à peu près la même quantité d'encre, donc à peu
    // près la même impression — une rupture de registre bien réelle, mais de trop faible
    // amplitude pour qu'on la remarque sans comparer.
    // 0,16. Elle est passée par 0,30 puis 0,45, sur l'idée qu'une fumée qui se disperse
    // s'éclaircit. L'idée reste juste, mais elle s'additionnait à l'étalement du fondu :
    // deux effets d'affaiblissement empilés, et un halo qu'on ne voyait plus. Le fondu
    // étant corrigé ci-dessus, la dilution redevient ce qu'elle devait être — une nuance,
    // pas le réglage principal. La rupture est portée par la SATURATION, qui elle ne coûte
    // pas de présence.
    a *= 1.0 - 0.16 * voice;

    a = clamp(a, 0.0, 1.0);

    // RAMPE DE DENSITÉ — ce qui sépare une brume élégante d'un aplat coloré.
    //
    // La fumée n'avait qu'une teinte, `tint`, à opacité variable. Sur un fond clair, une
    // seule teinte ne peut produire qu'une chose : plus ou moins du même pastel. Aucune
    // profondeur, donc rien à regarder — le halo était propre et plat.
    //
    // Une vapeur éclairée ne se comporte pas ainsi : là où elle est épaisse elle sature et
    // fonce, là où elle s'effiloche elle pâlit. On fait donc dépendre la COULEUR de
    // l'épaisseur, et non plus la seule opacité. Le halo gagne un cœur et des bords sans
    // qu'on ait ajouté le moindre calque.
    half3 hue = mix(edgeCol.rgb, coreCol.rgb, half(smoothstep(0.10, 0.90, body)));
    return half4(hue * half(a) * color.a, half(a) * color.a);
}
