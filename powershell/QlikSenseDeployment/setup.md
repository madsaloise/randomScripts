## Opsætning, i denne rækkefølge

Det kører ikke noget at oprette pipelinen, men **kør den ikke**, før trin 1–6 og trin 8 er på plads. Ved første run opretter Azure DevOps automatisk manglende environments, uden approvals.

1. **Agents:** én på hver Qlik-server, hver i sin egen agent pool:
   - `Qlik-Test-Agent` på Test-serveren: kører Export og Unmark.
   - `Qlik-Prod-Agent` på produktionsserveren: kører Preprod, Prod, RP og Cleanup.

   Package flyttes mellem agents via Azure DevOps, så de to servere behøver aldrig at kunne nå hinanden. Begræns begge pools til denne pipeline.
2. **Service accounts til agents:** kør hver agent som en domæne-service account (ikke en lokal konto, Network Service eller Local System). QRS-clienten logger ind med Windows-godkendelse som den konto, så den skal:
   - være Qlik-bruger med admin-rettigheder i QMC på sin server (export, import, publish, replace, copy og delete af apps, administration af reload tasks og opdatering af custom properties)
   - kunne logge ind via virtual proxy på `https://<server>`. 
   - (produktions-agent) have skriveadgang til RP-share og backup-mappe. 
3. **Environments:** Pipelines → Environments → opret `Qlik-Preprod` og `Qlik-Prod`. På `Qlik-Prod`: **⋮ → Approvals and checks → Approvals**, og tilføj approvers. Det er den eneste approval: før Prod opdateres.

4. **Custom properties på Test:** opret to i QMC → Custom properties, begge med resource type Apps:
   - `DeployStatus` med én værdi: `ReadyForDeploy`. Markerer apps til næste release og fjernes automatisk i Clean up.
   - `Environment` med (mindst) værdien `RP`. Markerer de apps, der også skal til RP-netværket. Den bliver siddende, så en RP-app kommer med til RP ved hver release.

   Tilføj security rules, så kun release-ansvarlige kan sætte dem. Samt evt. en security rule således, at man ikke kan duplicate apps med `DeployStatus = ReadyForDeploy`.
5. **Qlik:**
   - streams `Preprod` og `Prod` findes på produktionsserveren, og data connections har samme navne på begge servere.
   - Test, produktionsserveren og RP kører samme Qlik-version. En .qvf fra en nyere version kan ofte ikke importeres i en ældre.
6. **Repository:** udfyld `scripts/config.psd1` og push mappen til et Git-repository i jeres Azure DevOps-projekt. Beskyt branchen, så ændringer kræver en pull request.
7. **Opret pipelinen:** Pipelines → Pipelines → **New pipeline** → **Azure Repos Git** → repository'et → **Existing Azure Pipelines YAML file** → `/azure-pipelines.yml` → brug pilen ved siden af **Run** og vælg **Save**.
8. **Timeouts:** jobs får timeout efter 60 minutter som standard. Hvis en release tager længere tid (fulde apps, reloads), så tilføj `timeoutInMinutes: 180` til jobbene i `azure-pipelines.yml`.