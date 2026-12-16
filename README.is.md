[Русский](README.md) | [English](README.en.md) | [中文](README.zh.md) | **Íslenska**

# gpx — vernd og fjaraðgangur fyrir GL.iNet beina með GoodPass

## Um verkefnið

**gpx** er eitt skipanalínuforrit með einfaldri tölusettri valmynd (1, 2, 3…) fyrir þrjár gerðir tækja:

| Tæki | Hvað gpx gerir |
|---|---|
| **Beinir** GL.iNet (mótald) | Sendir alla netumferð tækjanna á bak við hann eingöngu um dulkóðuð GoodPass göng. Ef göngin detta niður er ekkert net og raunveruleg IP-tala lekur aldrei út (kill switch). Kemur í veg fyrir óumbeðnar uppfærslur á fastbúnaði, breytir hlutverki í GoodPass og heldur úti varanlegum SSH-göngum að þjóninum þínum |
| **Tölva notanda** | Sýnir alla beina sem tengdir eru um gpx göng og stöðu þeirra: tengdur/ótengdur, vernd, uppfærslur, hlutverk, fastbúnaður. Opnar SSH á hvaða beini sem er með einni skipun og athugar tengingar |
| **Milliþjónn** | VPS eða tölva með opinbera IP-tölu. Beinar og tölvur hittast þar, jafnvel þótt öll tækin séu á bak við NAT |

### Til hvers

- **Feldu raunverulegu IP-töluna.** Tækin á bak við beininn komast á netið eingöngu um valinn GoodPass hnút, til dæmis í öðru landi. Ef göngin rofna hættir netið í stað þess að fara beint út.
- **Engin handvirk uppsetning.** Það sem áður var löng leiðbeining með tugum skipana er nú einn liður í valmynd með innbyggðri athugun.
- **Náðu til fjarlægra beina.** Beinir heima hjá ættingja eða í öðru landi er yfirleitt á bak við NAT þjónustuaðilans og ekki hægt að tengjast honum. gpx heldur sjálft úti göngum að þjóninum þínum og þú skráir þig inn með nafni: `ssh gpx-tbilisi`.
- **Sjáðu allt í einu.** Úr tölvunni sérðu hvaða beinar eru tengdir og hvort vernd er virk á þeim.
- **Beinar sem þegar eru uppsettir.** gpx þekkir uppsetningu sem áður var gerð handvirkt og skemmir hana ekki.

---

## Uppsetning — ein lína á hvaða tæki sem er

Beinir (SSH-útstöð eða GoodCloud → Terminal), tölva eða VPS — sama skipunin:

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
```

Eftir uppsetningu spyr gpx **einu sinni** hvers konar tæki þetta er og man svarið:

```
  1) Beinir (GL.iNet mótald)     — vernd, uppfærslur, göng að þjóninum
  2) Tölva notanda               — SSH á beina, athugun tenginga
  3) Milliþjónn                  — VPS eða tölva með opinbera IP sem tengir alla
```

Eftir það keyrir þú bara `gpx`. Breyttu gerðinni í valmyndinni eða með `gpx device router|pc|server`.

- Uppsetningin **breytir engu**: þú kveikir sjálf(ur) á vernd, uppfærslubanni og göngum.
- Á beini fer forritið í `/etc/gpguard` og lifir af endurræsingu og uppfærslu fastbúnaðar. Á tölvu fer það í `~/.local/share/gpx`, án root-réttinda.
- Uppfæra: valmyndarliðurinn „Uppfæra gpx“ eða `gpx update`.

> Viðmót forritsins er á rússnesku.

---

## Valmynd beinis

| Liður | Hvað hann gerir |
|---|---|
| 1. Vernd | Lás 1: engin bein leið lan→wan. Lás 2 (`KS_FWD`): „aðeins um göngin“, virkar jafnvel þótt lás 1 sé opnaður. DNS-lás, slökkt á IPv6 og UPnP. Athugun, lifandi prófun með „sýndarbiðlara“, umferð hvers tækis (göng / framhjá) |
| 2. Uppfærslur | Beinirinn hvorki leitar að né sækir uppfærslur nema þú segir til. GoodCloud virkar áfram |
| 3. Hlutverk | Gera MT3000 að GoodPass hnút (fastbúnaður 4.11.1 leyfir það ekki) eða biðlara, með afturköllun |
| 4. SSH-aðgangur | Varanleg göng að milliþjóninum. Tenging krefst tveggja afritana og límingar |

## Valmynd tölvu

Aðalskjárinn sýnir beinana sem tengdir eru um gpx göng (tengdur / ótengdur). Liðir: tengjast beini, ítarleg tafla, athugun tenginga, senda lykilinn þinn á beini (innskráning án lykilorðs), setja upp milliþjón, bæta við beini, gefa nafnlausum göngum nafn, uppfæra `~/.ssh/config`, aðrar tengingar úr `~/.ssh/config`.

```
#   BEINIR           TENGING    VERND         UPPFÆRSLUR   HLUTVERK  FASTBÚNAÐUR
1   tbilisi          ✓ tengdur  ✓ virk        ✓ bannaðar   biðlari   4.11.1
2   minsk            ✗ ótengdur -
```

---

## SSH á fjarlæga beina um milliþjón

```
 tölva ──ssh──► milliþjónn ◄══göng══ beinir „tbilisi“
               (opinber IP) ◄══göng══ beinir „minsk“
```

Bæði beinirinn og tölvan tengjast þjóninum **sjálf** (útleiðandi tengingar), svo NAT á hvorum endanum sem er skiptir engu máli.

| Milliþjónn | Hvenær | Hvernig |
|---|---|---|
| **Þessi tölva** | hún er með opinbera IP-tölu, eða beinir þjónustuaðilans framsendir gátt á hana | tölva: `gpx` → 5 → 2 |
| **VPS** | tölvan er ekki með opinbera IP-tölu | tölva: `gpx` → 5 → 1 (gpx setur sig sjálft upp á VPS) |

Á þjóninum er búinn til notandinn `rtunnel`: ekkert lykilorð, engin skel, aðeins göng, ein gátt á hvern beini. Krefst Linux með OpenSSH 8.2+.

### Tengja beini — tvisvar afritað og límt

1. **Beinir:** `gpx` → 4 → 1. Sláðu inn nafn (t.d. `tbilisi`) og vistfang þjónsins. Þú færð línu `GPX-JOIN v1 tbilisi ssh-ed25519 AAAA...`
2. **Tölva:** `gpx` → 6, límdu línuna inn. Þú færð svarið `GPX-OK v1 tbilisi 203.0.113.10 22 rtunnel 2223`
3. **Beinir:** `gpx` → 4 → 2, límdu svarið inn. Göngin opnast og endurheimta sig sjálf eftir rof og endurræsingu.

Síðan í tölvunni: `gpx` → 4 (innskráning án lykilorðs), `gpx` → 8, og þá virkar `ssh gpx-tbilisi` úr hvaða útstöð sem er.
Beinir sem var tengdur handvirkt fyrir gpx birtist sem `port-2223`; liður 7 gefur honum nafn án þess að breyta neinu.

---

## Skipanir án valmyndar

```text
gpx | gpx device [router|pc|server] | help | version | update [útgáfa]
Tölva:    gpx routers [--full] | connect NAFN | net-check
Beinir:   gpx status | check | summary | protect on|off|status | test up|run|down|clients
          gpx noupdate on|off|status | role status|node|client|restore
          gpx link request NAFN ÞJÓNN[:GÁTT] | answer 'GPX-OK ...' | on | off | status
Þjónn:    gpx-hub list | add 'GPX-JOIN ...' | ssh NAFN | remove NAFN | import NAFN GÁTT | init
```

Rofar á undan skipun: `-n` sýnir hvað yrði gert án þess að breyta neinu; `-y` sleppir spurningum.
Allt sem breytir vernd, hlutverki eða aðgangi segir fyrst hverju verður breytt og spyr `[y/N]`.

## Öryggi

- Uppsetningarforritið sækir kóða frá GitHub um HTTPS og keyrir hann. Engin undirskrift er til staðar. Festu merki (tag) til að fá sömu útgáfu alls staðar: `sh -c "$(curl -fsSL .../install.sh)" - v0.4.0`.
- Á þjóninum hefur hver beinir sinn eigin lykil og gátt (`restrict,port-forwarding,permitlisten="GÁTT"`), svo hann getur ekki tekið gátt annars beinis. `rtunnel` hefur hvorki skel né lykilorð.
- Beinirinn samþykkir hýsilykil þjónsins við fyrstu tengingu, eins og `ssh` gerir. Tengstu í fyrsta sinn þegar þú ert viss um að vistfangið sé þjónninn þinn.
- Lykill beinisins `/etc/gpguard/id_dropbear` lendir í afritum af stillingum beinisins. Ef afrit lekur: `gpx-hub remove NAFN` og tengdu beininn aftur.
- „Senda lykil“ / „Leyfa lykil“ veita þeim lykli **root**-aðgang að beininum. Notaðu aðeins þína eigin lykla.

## Takmarkanir

- `curl ifconfig.me` í stjórnborði beinisins sýnir IP-tölu þjónustuaðilans: það er eigin umferð beinisins, ekki leki. Prófaðu tækin með valmynd 1 → 4.
- Gáttaframsending á tæki á bak við beininn virkar ekki meðan vernd er virk.
- Tæki með aðra nettengingu (farsímagögn, annað Wi-Fi) fer framhjá beininum.
- Prófað á GL-MT3000 með fastbúnaði 4.11.x. Aðrar GL.iNet gerðir virka líklega en hafa ekki verið prófaðar.

## Þróun

```sh
sh tests/run.sh                                         # prófanir: staðgenglar í stað uci, iptables, ssh
SHELL_UNDER_TEST="busybox sh" busybox sh tests/run.sh   # eins og á beininum
```

POSIX sh: keyrir í busybox ash (beinir), dash og bash. MIT-leyfi.
