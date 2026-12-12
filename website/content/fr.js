import {seoCopy} from './seo.js';
import showcase from './showcase-fr.js';
import {prices} from './pricing.js';
import compare from './comparison-fr.js';
// French copy for the public website, in the terms of Sky Studio's French pages. Product behavior remains in the Mac app.
// The App has no French interface, so its buttons are named as it shows them, in English.
const price=prices('fr');
// French sets a no-break space inside « » and before : ; ! ? The copy is typed with plain spaces and gets them here.
const typeset=value=>typeof value==='string'?value.replace(/« /g,'« ').replace(/ (?=[»:;!?])/g,' ')
  :Array.isArray(value)?value.map(typeset):value&&typeof value==='object'?Object.fromEntries(Object.entries(value).map(([key,item])=>[key,typeset(item)])):value;
export default typeset({
  showcase, seo:seoCopy.fr,
  lang: 'fr', locale: 'fr_FR', name: 'Français',
  nav: ['Fonctions', 'Documentation'],
  download: 'Télécharger pour Mac', watch: 'Voir la démo', menu: 'Menu', close: 'Fermer',
  skip: 'Aller au contenu', home: 'Accueil', back: 'Retour à SkyCut',
  hero: ['Vous dirigez', 'L’IA monte'],
  intro: 'Le montage vidéo avec vos mots',
  compatibility: 'Puce Apple macOS 15+',
  badges: ['Natif sur Mac', 'Montage par IA', 'Contrôle total'],
  imageAlt: 'Un brise-glace en Antarctique et un manchot au-dessus d’une timeline multipiste illustrée',
  sceneLabel: 'Timeline 3D interactive Faites glisser pour explorer',
  motionPause: 'Mettre l’animation en pause', motionPlay: 'Reprendre l’animation',
  edit: 'Votre timeline Vos choix',
  editBody: 'Coupez superposez animez Chaque réglage reste entre vos mains',
  filmTitle: 'Monté avec SkyCut', filmName: 'Antarctica',
  filmBody: 'Un court métrage de Sky Lu Créé avec Sky Studio Monté dans SkyCut',
  filmCaption: 'Voir le film', previous: 'Image précédente', next: 'Image suivante',
  filmAlt: 'Une image d’Antarctica le court métrage monté dans SkyCut',
  // One description per still, in the order ship penguin dive campfire
  filmStills: ['Un brise-glace vu du ciel avance dans la banquise antarctique', 'Un homme en veste jaune assis sur la glace parmi des manchots royaux', 'Un plongeur ajuste son masque bleu avant de se mettre à l’eau', 'Des danseurs coiffés de plumes autour d’un feu de camp la nuit'],
  native: 'Conçu pour votre Mac', nativeBody: 'Une vraie timeline Une app native Votre façon de travailler',
  available: 'Disponible', coming: 'Bientôt', notify: 'Me prévenir',
  platformNames: ['Mac puce Apple', 'Mac Intel', 'Windows'],
  downloadNote: 'Version Mac publique actuelle Les versions Intel et Windows ne sont pas encore disponibles',
  getting: 'Premiers pas',
  pricing: {
    ...prices('fr'), compare,
    title: 'Tarifs', intro: 'Commencez gratuitement avec le montage par IA Passez à Pro pour exporter sans filigrane',
    aiNote: 'Montage par IA gratuit Sans compte',
    free: 'Gratuit', freePrice: 'Gratuit pour toujours',
    freeSummary: 'Montage complet et montage par IA Sous-titres enregistrement d’écran et outils Exports avec filigrane', freeCompare: 'Voir la comparaison complète',
    billedYearly: 'Facturé à l’année', saving: 'Économisez {amount} par rapport à 12 mensualités',
    pro: 'Pro',
    monthlyLabel: 'Mensuel', yearlyLabel: 'Annuel', month: '/ mois', year: '/ an',
    monthlyCredits: 'Aucun crédit inclus', yearlyCredits: '1 000 crédits Sky Studio par année payée',
    buy: 'Acheter Pro', login: 'Connectez-vous à Sky Studio pour acheter',
    devices: 'Pro est prévu pour une personne sur 2 Mac maximum',
    clients: 'Utilisez votre propre client Claude ou Codex',
    tax: 'Prix en dollars américains hors taxes Les taxes locales s’ajoutent au paiement',
    cancel: 'Résiliez le renouvellement automatique à tout moment Pro reste actif jusqu’à la fin de la période payée',
    refund: 'Les paiements ne sont pas remboursables sauf si la loi l’exige',
    credits: 'Créer des images et des vidéos améliorer des vidéos et utiliser les voix Sky Studio consomme des crédits Sky Studio achetés séparément',
    wechat: '',
  },
  faqTitle: 'Bon à savoir',
  faq: [
    ['Qu’est-ce que SkyCut', 'Un logiciel de montage vidéo IA pour Mac signé Sky Lu Il fait partie de la famille Sky Studio Montez à la main sur une timeline multipiste ou laissez Claude et Codex monter pour vous'],
    ['Quel Mac me faut-il', 'Un Mac avec puce Apple et macOS 15 ou version ultérieure La transcription automatique demande macOS 26. Les versions pour Mac Intel et Windows ne sont pas encore disponibles L’interface de l’app existe en anglais en chinois simplifié et en espagnol'],
    ['Comment fonctionne le montage par IA', 'Connectez un client MCP compatible comme Claude Desktop Claude Code ou Codex L’IA monte sur la timeline où vous pouvez vérifier et affiner chaque modification Cela fonctionne avec toutes les formules et sans compte'],
    ['Combien coûte SkyCut', `Gratuit pour toujours montage par IA compris Les exports portent un filigrane Pro coûte ${price.symbol}${price.monthly} par mois ou ${price.symbol}${price.yearly} par an Il retire le filigrane et ajoute les styles de montage et les fiches de savoir-faire de Sky Studio`],
    ['Me faut-il un compte Sky Studio', 'Pas pour monter Le montage par IA fonctionne sans compte Il vous en faut un pour acheter Pro et pour les services Sky Studio Créer des images et des vidéos améliorer des vidéos et utiliser les voix Sky Studio consomme des crédits Sky Studio'],
    ['Tout reste-t-il sur mon Mac', 'Le montage et les fichiers de projet restent sur votre Mac Les clients IA connectés et la génération dans le cloud peuvent recevoir le contenu nécessaire à vos demandes Vérifiez ce que vous partagez et les services que vous connectez']
  ],
  newsletterTitle: 'Restons en contact', newsletterBody: 'Nouvelles fonctions Nouvelles possibilités',
  email: 'Adresse e-mail', emailPlaceholder: 'vous@example.com',
  newsletterChoice: 'Je veux recevoir la newsletter SkyCut',
  intelChoice: 'Prévenez-moi quand la version Mac Intel sera disponible',
  windowsChoice: 'Prévenez-moi quand la version Windows sera disponible',
  languageLabel: 'Langue des e-mails', signup: 'Tenez-moi au courant',
  consent: 'Choisissez ce que vous voulez recevoir Désinscription possible à tout moment',
  privacy: 'Confidentialité', subscriptionTitle: 'Uniquement les nouvelles qui vous intéressent',
  subscriptionBody: 'Une annonce de plateforme la newsletter ou les deux',
  subscribeSuccess: 'Vous êtes sur la liste Nous vous écrirons dès qu’il y aura du nouveau',
  subscribeUnavailable: 'L’inscription par e-mail n’est pas encore ouverte Réessayez plus tard',
  subscribeError: 'Impossible d’enregistrer vos choix Réessayez plus tard',
  subscribeInvalid: 'Saisissez une adresse e-mail valide et choisissez au moins une option',
  subscribeBusy: 'Patientez un instant avant de réessayer',
  subscribeSending: 'Envoi en cours',
  noJs: 'Activez JavaScript pour vous inscrire par e-mail Le reste du site fonctionne sans',
  footer: 'Vous dirigez L’IA monte', by: 'Par Sky Lu', support: 'Contact',
  docsTitle: 'Tout part d’une idée.', docsLead: 'Quatre étapes jusqu’à votre premier montage.',
  docsVideo: {
    title: 'Comment installer SkyCut sur Mac',
    description: 'Installez SkyCut et ouvrez-le pour la première fois. L’enregistrement est muet et ses sous-titres sont activés par défaut.',
    fallback: 'Télécharger la vidéo d’installation',
  },
  docsSteps: [
    ['Installez SkyCut', 'Téléchargez la version Mac, ouvrez l’image disque et glissez SkyCut dans Applications. Il vous faut un Mac avec puce Apple et macOS 15 ou version ultérieure. L’interface de l’app existe en anglais, en chinois simplifié et en espagnol ; cette page cite ses boutons en anglais.'],
    ['Importez vos rushes', 'Créez un projet et importez vos clips. Disposez l’image, le son et les sous-titres sur la timeline.'],
    ['Connectez votre IA', 'Ouvrez Settings → Connect AI et choisissez Claude Desktop, Claude Code ou Codex. Le montage par IA est gratuit et ne demande ni compte ni clé Sky Studio. Pour utiliser Pro sur ce Mac ou un service Sky Studio, cliquez sur « Connect Sky Studio » dans Settings → Sky Studio ; dans le navigateur, connectez-vous, saisissez le code affiché par SkyCut et cliquez sur « Autoriser ». Vous pouvez aussi coller une clé avec « Paste a key instead ». Créer des images et des vidéos, améliorer des vidéos, utiliser les voix Sky Studio et changer la voix d’un clip consomme des crédits.'],
    ['Vérifiez et exportez', 'Lisez le montage, peaufinez les détails et exportez. Le panneau d’export indique si un filigrane sera ajouté. La génération dans le cloud est facturée à part, en crédits Sky Studio.']
  ],
  docsCompatibility: 'Rester à jour',
  docsCompatibilityBody: 'Ces étapes décrivent la version publique actuelle. À partir de la version 0.18.70, SkyCut se met à jour tout seul : une nouvelle version se télécharge en arrière-plan et s’installe quand vous quittez SkyCut, ou tout de suite avec « Restart and Update ». Si votre copie est plus ancienne, téléchargez SkyCut une nouvelle fois depuis ce site. Dans Settings → General → Software Update, vous pouvez désactiver le téléchargement et l’installation automatiques ; SkyCut continue alors de rechercher les mises à jour et affiche « New Version » dans la barre d’outils.',
  docsClients: 'Clients IA compatibles',
  docsClientsBody: 'La connexion de Claude Desktop, Claude Code et Codex est intégrée. Les autres clients doivent prendre en charge MCP en local via stdio. Une conversation ChatGPT ordinaire dans le navigateur ne peut pas se connecter directement au serveur MCP local de SkyCut.',
  docsKey: 'Ouvrir Sky Studio',
  privacyTitle: 'Votre boîte mail. Votre choix.',
  privacyLead: 'Ce que ce site recueille, et pourquoi.',
  privacySections: [
    ['Nouvelles par e-mail', 'Quand vous vous inscrivez, nous recueillons votre adresse e-mail, vos trois choix (newsletter SkyCut, disponibilité pour Mac Intel et disponibilité pour Windows), votre langue, ainsi que les dates d’inscription et de mise à jour. Ces données sont enregistrées dans une feuille de calcul Google de Sky Studio ; Google agit comme notre sous-traitant. Nous les utilisons uniquement pour vous envoyer les types de messages que vous avez choisis.'],
    ['Conservation et désinscription', 'Nous conservons vos données d’inscription jusqu’à ce que vous vous désinscriviez ou demandiez leur suppression. Pour vous désinscrire ou faire supprimer vos données, écrivez à support@skycut.app.'],
    ['Préférences du site', 'Nous enregistrons vos préférences de langue et d’animation dans votre navigateur. Nous n’ajoutons aucun traceur publicitaire. Les prestataires d’hébergement et de messagerie peuvent traiter les informations techniques nécessaires à leurs services.'],
    ['Film et téléchargements', 'La lecture de la démo charge la vidéo depuis downloads.skylu.ai. Le téléchargement de l’app Mac passe par le service de téléchargement existant de Sky Lu.'],
    ['L’app Mac', 'Cette page concerne le site web. Les outils d’IA connectés et les services Sky Studio traitent les données selon leurs propres règles. Votre projet de montage reste sur votre Mac ; le contenu utilisé dans une demande au cloud peut être envoyé au service que vous choisissez. Pour rechercher une nouvelle version, SkyCut lit un petit fichier sur skylu.ai environ une minute après son ouverture, puis une fois par jour tant qu’il est ouvert ; les nouvelles versions se téléchargent depuis downloads.skylu.ai. Ces requêtes ne contiennent aucune information de compte, aucune clé Sky Studio ni aucun identifiant de vous ou de votre Mac ; comme toute requête web, elles transmettent votre adresse IP et votre préférence de langue.']
  ],
  errorTitle: 'Un peu à côté de la timeline.', errorBody: 'Cette page n’existe pas. Revenons à l’accueil.'
});
