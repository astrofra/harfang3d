# HARFANG Studio · Geometry Viewer et Surface Baker

[Ouvrir la maquette interactive](index.html) · [Studio 0.9.9 de référence](studio-reference.png) · [UV et normales](inspect.png) · [Calcul en arrière-plan](background.png)

**Proposition UX** — Ouvrir un `.geo` depuis *Project* dans un onglet autonome. L’artiste peut inspecter une géométrie, préparer son atlas et comparer ses cartes sans créer de scène. Le panneau de gauche règle l’affichage. Celui de droite définit les fichiers à produire.

[![Vue d’ensemble de Scout en argile avec son atlas UV1 et les cartes calculées](overview.png)](overview.png)

## Parcours en trois gestes

1. **Inspecter.** Double-cliquer sur le modèle. Studio cadre l’objet et lui attribue des matériaux de prévisualisation par indice. Choisir *Materials*, *Plaster*, *Grey matte* ou *Clay*. Masquer un matériau, afficher les normales de sommets ou de faces, ou vérifier les coutures avec le damier. Ces choix restent locaux au viewer.
2. **Préparer.** Passer à *3D + UV*. Le canal consulté à gauche est indépendant de la destination à droite. Proposer *Bake only* si UV1 est exploitable, sinon *UV + Bake* sur un canal libre. Montrer le nom des sorties et signaler les conflits avant de lancer.
3. **Vérifier.** Continuer à naviguer pendant le calcul. À la fin, sélectionner une carte dans *Maps*, puis déplacer le séparateur *Compare* pour évaluer son effet sans changer de caméra. Dans Studio, proposer **Appliquer** ou **Écarter** après comparaison.

| Intention | Opération | Résultat |
| --- | --- | --- |
| Préparer un atlas de lightmap | UV only | Dépliage xatlas ou copie vers UV0–UV7. Sortie `.geo` seule. |
| Créer les UV et les cartes ensemble | UV + Bake | Géométrie, PNG et métadonnées AssetC. |
| Itérer sans déplacer les îlots | Bake only | PNG et métadonnées. Géométrie intacte. |

## Règles d’intégration

- **Garder les réglages courts.** Afficher la marge pour le dépliage et la dilatation pour la texture. Afficher le rayon de courbure et l’épaisseur maximale uniquement pour *Packed surface*. Exiger une autorisation explicite pour remplacer un canal occupé.
- **Rendre la scène facultative.** *Scene binding* reste désactivé. À l’activation, conserver les shaders d’origine. OpenPBR utilise UV1, `uAmbientMap` et le stage 6. Pour un shader personnalisé, permettre de choisir le programme, le sampler et le stage. Signaler les matériaux qui ne lisent pas la carte.
- **Ne jamais bloquer le viewport.** Lancer [Surface Baker](../../tools/surface_baker/README.md) dans un processus enfant sur une copie de travail. Conserver les paramètres de chaque tâche et le dernier rendu valide. *Background tasks* donne accès à l’étape, au temps écoulé, au journal et à l’annulation, même si l’onglet est fermé. En cas d’échec, afficher la cause et proposer de relancer. À l’application, vérifier que les sources n’ont pas changé puis recompiler via AssetC.

## Ce que montre la maquette

Ouvrir `index.html` dans un navigateur récent avec WebGL 2. Aucun serveur requis. La molette zoome, le glisser orbite et Maj + glisser déplace la vue. **F** recadre et **W** affiche le fil de fer. Les libellés suivent l’interface anglaise de Studio.

Le modèle original *Scout* et ses deux atlas sont embarqués. Les cartes UV1 proviennent d’un vrai bake CPU de 1 024 × 1 024 pixels. Le bouton de calcul **simule** une tâche asynchrone et réutilise ces cartes. Pour tester la commande réelle, télécharger le modèle via *File*, le placer sous `assets/robots/Scout.geo` et copier la commande du bouton *CLI*. Une commande avec `--scene` réécrit la scène indiquée.

**Périmètre lumière.** Le baker actuel calcule l’auto-occlusion, la courbure et l’épaisseur d’un seul maillage. Le dépliage prépare aussi les UV de lightmaps. Les sources lumineuses, les ombres entre objets et les rebonds indirects nécessiteront un calcul à l’échelle de la scène.

*Référence visuelle issue de Studio 0.9.9 sous DX11. Icône et polices issues de HARFANG Studio. Roboto © 2011 Google Inc., convertie en WOFF2 sous [licence Apache 2.0](Roboto-LICENSE.txt).*
