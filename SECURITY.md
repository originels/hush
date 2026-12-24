# Sécurité

**English:** please report vulnerabilities in private, from the **Security** tab of this repository, then
**Report a vulnerability**. Never open a public issue for one. You get a first answer within 7 days.
Hush's cryptography has not been audited by anyone outside the project yet.

Hush protège des recherches : une faille peut exposer des sources ou des personnes. Merci de la
signaler en privé, jamais dans une issue publique.

## Signaler une faille

Passe par l'onglet **Security** du dépôt, puis **Report a vulnerability**. Le message n'est visible
que par les mainteneurs.

Indique si possible :

- la version ou le commit concerné ;
- ce qu'un attaquant peut obtenir (lire un coffre, se faire passer pour un membre, suivre quelqu'un
  sur Tor…) ;
- les étapes pour reproduire, ou un fichier `.hush` de test sans données réelles.

Tu reçois une première réponse sous 7 jours. Une fois la faille corrigée, elle est publiée avec la
correction, et ton nom est cité si tu le souhaites.

## Ce qui compte

- le chiffrement du fichier `.hush` et des projets (`docs/FORMAT.md`) ;
- les signatures de l'historique et des décisions (rôles, exclusions, transfert) ;
- les liens d'invitation, la salle d'attente et la synchronisation par Tor (`docs/SYNC.md`) ;
- toute fuite de données en clair sur le disque, dans les journaux ou sur le réseau.

## État actuel

La cryptographie de Hush n'a pas encore été vérifiée par un audit externe. Les primitives sont
standard (Argon2id, XChaCha20-Poly1305, Ed25519), mais leur assemblage n'a été relu par personne
d'autre que l'auteur.

Ce qui n'est pas encore fait, à savoir avant de s'y fier :

- la clé d'un projet ne change pas quand un membre en sort : il ne reçoit plus rien, mais garde ce qu'il a ;
- l'adresse Tor d'un membre n'est pas cachée à qui la connaît (elle ne répond qu'aux membres et aux liens
  valables) ;
- le compte n'est pas chiffré sur l'appareil : un Mac compromis le donne ;
- le coffre ne se verrouille pas tout seul.
