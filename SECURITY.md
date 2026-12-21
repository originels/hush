# Sécurité

Hush protège des enquêtes : une faille peut exposer des sources ou des personnes. Merci de la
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

- le chiffrement du fichier `.hush` et des enquêtes (`docs/FORMAT.md`) ;
- les signatures de l'historique et des décisions (rôles, exclusions, transfert) ;
- les liens d'invitation, la salle d'attente et la synchronisation par Tor (`docs/SYNC.md`) ;
- toute fuite de données en clair sur le disque, dans les journaux ou sur le réseau.

## État actuel

La cryptographie de Hush n'a pas encore été vérifiée par un audit externe. Les primitives sont
standard (Argon2id, XChaCha20-Poly1305, Ed25519), mais leur assemblage n'a été relu par personne
d'autre que l'auteur.
