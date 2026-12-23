# Traductions de Hush

Hush est écrit en français ; chaque autre langue est un fichier `<langue>.json` qui associe chaque
texte français à sa traduction. Un texte absent reste en français.

| Fichier | Langue |
|---|---|
| `en.json` | anglais (langue par défaut si celle du Mac n'est pas disponible) |
| `es.json` | espagnol |
| `pt-BR.json` | portugais du Brésil |
| `ru.json` | russe |
| `ar.json` | arabe (de droite à gauche) |
| `fa.json` | persan (de droite à gauche) |
| `zh-Hans.json` | chinois simplifié |
| `de.json` | allemand |
| `tr.json` | turc |
| `fr.json` | français : seulement les formes au singulier des textes avec un nombre |

## Corriger ou ajouter une traduction

```bash
python3 scripts/i18n.py check     # ce qui manque ou ne colle plus, langue par langue
```

- Garde les `%@` (un texte) et `%lld` (un nombre) : ils sont remplacés à l'affichage. Pour changer leur
  ordre, numérote-les : `%2$@ … %1$@`.
- Un texte avec un nombre qui change les mots prend ses formes de pluriel (catégories CLDR) :
  `"%lld éléments": {"one": "%lld item", "other": "%lld items"}`. Le russe a `one`, `few`, `many`,
  `other` ; l'arabe `zero`, `one`, `two`, `few`, `many`, `other` ; le chinois seulement `other`.
- Les textes viennent du code (`Text("…")`, `tr("…")`) et du cœur Rust (`i18n/core.txt`).
  Après un changement dans l'app : `python3 scripts/i18n.py extract` met à jour `i18n/keys.txt`.

## Lexique

On tutoie en français ; les autres langues gardent le ton direct de l'app (anglais neutre, « tú »,
« você », « du », « sen », « ты » évité au profit de « вы », « شما » en persan, « 你 » en chinois).

| Français | English | Español | Português (BR) | Deutsch | Türkçe | Русский | العربية | فارسی | 简体中文 |
|---|---|---|---|---|---|---|---|---|---|
| coffre | vault | bóveda | cofre | Tresor | kasa | хранилище | خزنة | گاوصندوق | 保险库 |
| projet | project | proyecto | projeto | Projekt | proje | проект | مشروع | پروژه | 项目 |
| nœud personnalisé | custom node | nodo personalizado | nó personalizado | eigener Knoten | özel düğüm | свой узел | عقدة مخصصة | گره دلخواه | 自定义节点 |
| élément | item | elemento | item | Eintrag | öğe | элемент | عنصر | مورد | 条目 |
| carte | card | tarjeta | cartão | Karte | kart | карточка | بطاقة | کارت | 卡片 |
| flèche (entre deux cartes) | arrow | flecha | seta | Pfeil | ok | стрелка | سهم | پیکان | 箭头 |
| lien (adresse web, invitation) | link | enlace | link | Link | bağlantı | ссылка | رابط | پیوند | 链接 |
| point d'étape | checkpoint | punto de control | ponto de controle | Zwischenstand | kontrol noktası | контрольная точка | نقطة حفظ | نقطهٔ ثبت | 检查点 |
| jalon | milestone | hito | marco | Meilenstein | kilometre taşı | веха | معلم | نقطهٔ عطف | 里程碑 |
| code de secours | recovery code | código de recuperación | código de recuperação | Wiederherstellungscode | kurtarma kodu | код восстановления | رمز الاسترداد | کد بازیابی | 恢复码 |
| partage | share | paquete compartido | compartilhamento | Freigabe | paylaşım | пакет для передачи | حزمة مشاركة | بستهٔ اشتراک | 共享包 |
| corbeille | Trash | Papelera | Lixeira | Papierkorb | Çöp Kutusu | Корзина | سلة المهملات | سطل زباله | 废纸篓 |
| salle d'attente | waiting room | sala de espera | sala de espera | Warteraum | bekleme odası | зал ожидания | غرفة الانتظار | اتاق انتظار | 等候室 |
| propriétaire / admin / rédacteur / lecteur | owner / admin / editor / reader | propietario / admin / editor / lector | proprietário / admin / editor / leitor | Eigentümer / Admin / Bearbeiter / Leser | sahip / yönetici / editör / okuyucu | владелец / админ / редактор / читатель | المالك / مشرف / محرر / قارئ | مالک / مدیر / ویرایشگر / خواننده | 所有者 / 管理员 / 编辑者 / 读者 |
| successeur | successor | sucesor | sucessor | Nachfolger | halef | преемник | الخلف | جانشین | 继任者 |
| relais (Tor) | relay | repetidor | retransmissor | Relais | aktarıcı | узел | مُرحِّل | رله | 中继 |
| empreinte | fingerprint | huella | impressão digital | Fingerabdruck | parmak izi | отпечаток | بصمة | اثر انگشت | 指纹 |
