# Qlik Sense deployment

Opsætning af pipelinen er beskrevet i [setup.md](setup.md).

```
Test (apps markeret DeployStatus = ReadyForDeploy)
  └─ 1 Export ──▶ 2 Preprod stream ──[approval]──▶ 3 Prod stream ──▶ 4 RP shared folder ──▶ 5+6 Clean up
    (Test agent)    (prod agent)                    (prod agent)       (prod agent)          (begge agents)
```

| Fil | Hvad den gør |
|---|---|
| `azure-pipelines.yml` | Selve pipelinen. Kører kun, når den startes manuelt. |
| `scripts/1-Export-FromTest.ps1` | Eksporterer alle markerede apps fra Test **med data** (så felt-indstillinger som "Always one selected value" overlever) + `manifest.json`, hvor det også noteres, om appen er markeret `Environment = RP`. Publiceres som `package`-artifact. |
| `scripts/2-Deploy-ToPreprod.ps1` | Tager backup af de Preprod-apps, der bliver erstattet, og importerer derefter til Preprod-streamen: erstatter en eksisterende app med samme navn eller publicerer en ny. Kører reload, som skifter Test-data ud med produktionsdata og tjekker, at load-scriptet virker på produktionsserveren. |
| `scripts/3-Promote-ToProd.ps1` | Tager backup af de Prod-apps, der bliver erstattet, og kopierer derefter de testede Preprod-apps (med data) til Prod-streamen på samme måde. |
| `scripts/4-Export-ForRP.ps1` | Eksporterer de fulde Prod-apps, **inklusive data**, som .qvf-filer til `<RPSharePath>\RP_<ReleaseId>\` til overførsel via USB. **Kun apps, der på Test også er markeret `Environment = RP`.** Er ingen apps i releasen markeret, eksporteres der intet. |
| `scripts/5-Remove-Backups.ps1` | Efter et vellykket run: sletter backups, der er ældre end de seneste tre (config) releases. |
| `scripts/6-Unmark-OnTest.ps1` | Efter et vellykket run: fjerner release-custom property'en fra apps på Test (på Test-agenten). Giver kun en advarsel ved fejl. |
| `scripts/QlikDeploy.psm1` | Moduler til at interagere med QRS API. |
| `scripts/QlikClasses/SenseQRSClient.ps1` | MCHs `QRSClient`-class, der kalder QRS API'et. |
| `scripts/config.psd1` | Servernavne, streams, custom properties, RP-share og backup-mappe. |

## Sådan laver I en release

1. Markér apps på Test med `DeployStatus = ReadyForDeploy`. Apps, der også skal til RP, skal desuden have `Environment = RP`. **Lad markerede apps være, til run'et er færdigt:** eksporten tager appen, som den er, når pipelinen kører, så ændringer derefter kommer ikke med i releasen.
2. **Run pipeline.** Den eksporterer, deployer til Preprod og venter på approval til Prod. Ved første run skal I måske klikke **Permit**, så pipelinen må bruge agent pools og environments.
3. UAT i Preprod-streamen → **approve** Prod. Prod opdateres, .qvf-filerne for RP-apps lægges i RP-share, og Clean up sletter gamle backups og fjerner markeringen af apps på Test.
4. **RP:** kopiér mappen `RP_<ReleaseId>` fra RP-share til USB. På RP: importér hver .qvf i QMC og publicér den med "Replace existing app" oven på den eksisterende app (eller til streamen, hvis appen er ny på RP). Slet filerne fra USB-stikket bagefter.

**Én release ad gangen:** pipelinen stopper med det samme, hvis et tidligere run stadig er i gang, fx fordi det venter på approval. For at droppe en release: afvis (reject) dens approval eller cancel run'et. Apps forbliver markeret på Test.

## Gennemgang af en release

- **Run-navnet** er release-ID'et (fx `20261117.1`) og bruges også i navnene på backup- og RP-mapperne.
- **Export-loggen** viser de eksporterede apps. `package`-artifact'et (linket "published" på run-oversigten) indeholder `manifest.json`.
- **Preprod-loggen** viser for hver app: erstattet eller nyudgivet, reload-resultat og hvor backuppen ligger.
- **Approval:** approvers får besked og klikker **Review** på den ventende Prod-stage. De kan åbne loggene, kommentere og godkende eller afvise.
- **Advarsler** (fx en ny reload task uden schedule, eller en app der ikke blev afmarkeret) vises på run-oversigten.
- **Fejlet stage:** ret årsagen og brug **Rerun failed jobs**. Backups fra første forsøg bevares.
- **Historik:** Pipelines → Environments → `Qlik-Prod` → Deployments viser hver release, der er nået til Prod, med approver og tidspunkt.

## Godt at vide

- Eksisterende apps **erstattes på stedet** (replace), så de beholder deres ID, reload tasks, schedules, security, links og brugernes egne private sheets og community sheets. Apps matches på navn, så navnene skal være ens i alle miljøer. Skal en app omdøbes, så omdøb den i alle miljøer før næste release.
- Nye apps får en reload task uden schedule. Tilføj schedule i QMC én gang.
- **Hvis RP eller Clean up fejler:** Clean up kører kun, når alt før den er lykkedes. Fejler RP-eksporten, forbliver apps markeret på Test og kommer med igen i næste release.
- Prod får en kopi af Preprod-appen inklusive data, så Prod reloades ikke under releasen.
- **Backups:** i starten af Preprod- og Prod-stages eksporteres hver app, der er ved at blive erstattet, (med data) til `<BackupPath>\<ReleaseId>\Preprod\` eller `...\Prod\`. Fejler en backup, stopper stagen, før noget er ændret. Køres en fejlet stage igen, bevares den første backup. Efter et vellykket run slettes backup-mapper, der er ældre end de seneste `KeepBackupReleases` (standard 3: denne release og de to før). Et fejlet eller cancelled run sletter ingenting.
- **Gendannelse:** der er ingen automatisk rollback. Importér .qvf-filen fra backup-mappen i QMC og publicér den med "Replace existing app" oven på den live app. Så er den tilbage, som den var, inklusive data.
- **Data:** artifactet (gemmes så længe retention policy siger), agenternes work-mapper, backup-mappen, RP-share og USB-stikket indeholder alle produktionsdata.