// Localized interactive product demos. No service requests or billing.
// The demo translates one clip into the same seven subtitle languages on every page: those come from the English file.
import english from './showcase-en.js';
export default {
  ui:{
    agent:'Conversation avec l’IA',connected:'Connecté à SkyCut',thinking:'Réflexion',compose:'Qu’allez-vous créer ensuite',
    demo:'Démo interactive',pause:'Mettre la démo en pause',resume:'Reprendre la démo',replay:'Revoir',
    project:'Antarctique',library:'Bibliothèque',transitions:'Transitions',filters:'Filtres',audio:'Audio',inspector:'Projet',
    duration:'Durée',clips:'Clips vidéo',audioClips:'Clips audio',resolution:'Taille de sortie',
    subtitles:'Sous-titres',export:'Exporter',settings:'Réglages',add:'Ajouter',video:'Vidéo',music:'Musique',ambience:'Ambiance',voice:'Voix',
    original:'Original',translation:'Traduction',ready:'Prêt',complete:'Terminé',storyboard:'Storyboard',character:'Personnage',
    generating:'Génération',editing:'Montage',enhancing:'Amélioration',upscaled:'Amélioré en 1080p',
    language:'Langue des sous-titres',translateReady:'Sous-titres multilingues prêts',keepFps:'Garder la cadence d’origine',output:'Sortie',source:'Original',
    clipName:'Antarctique',light:english.ui.light,
  },
  scenes:[
    {
      kind:'create',title:'Dites-le et le film commence',intro:'Du scénario au personnage Des plans au montage final',
      prompt:'Crée un court métrage en Antarctique Commence sur un brise-glace puis suis un explorateur parmi les manchots et les baleines',
      steps:['Idée','Scénario','Personnage','Plans','Montage'],
      messages:['Recherche d’une histoire qui mérite d’être racontée','Écriture d’une histoire en trois plans en Antarctique','Création de l’explorateur qui mènera le voyage','Génération des plans du brise-glace des manchots et de la baleine','Agencement des plans ajout de la musique et du son'],
      done:'Votre idée est devenue un film',
    },
    {
      kind:'upscale',title:'Au plus près des détails',intro:'De 720p à 1080p Avec le grain d’origine',
      prompt:'Améliore cette vidéo 720p en 1080p Garde sa texture et sa cadence d’origine',
      steps:['Vérifier','Améliorer','Remplacer','Terminé'],
      messages:['Vérification des images et des réglages de sortie','Amélioration de la résolution sans perdre les détails','Amélioration terminée Remplacement des images sur la timeline','Les images en 1080p sont prêtes Chaque coupe reste en place'],
      done:'Une image plus nette De retour sur votre timeline',
    },
    {
      kind:'translate',title:'Une histoire Plus de langues',intro:'Traduisez les sous-titres et gardez chaque ligne synchronisée',
      prompt:'Traduis cette vidéo anglaise en français japonais allemand espagnol chinois simplifié et chinois traditionnel Garde chaque ligne synchronisée',
      steps:['Lire','Traduire','Aligner','Terminé'],
      messages:['Lecture des sous-titres d’origine et de leur minutage','Traduction en plusieurs langues','Alignement du minutage de chaque ligne','Les sous-titres multilingues sont prêts Changez de langue pour les voir'],
      done:'La même histoire dans plus de langues',
    },
  ],
  script:['Un brise-glace traverse la banquise vers l’Antarctique','Un explorateur rencontre un manchot et un nouveau compagnon','Une baleine glisse dans l’eau bleu profond Le voyage continue'],
  shots:['Cap au sud','Voir les manchots','Suivre la baleine'],
  characterName:'Explorateur polaire',
  languages:english.languages,translations:english.translations,captions:english.captions,
};
