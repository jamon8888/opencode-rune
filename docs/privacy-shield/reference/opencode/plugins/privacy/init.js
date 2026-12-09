// plugins/privacy/init.js — OpenCode (Rune), Lane A (Psychoscript JS, CommonJS)
//
// Pseudonymisation réversible locale branchée sur hacienda-engine.
//
//   v0.2.0 — UI complète :
//   - traitement par dossier activable/désactivable (panneau + réglages + commande)
//   - panneau « Privacy » : dossiers traités avec icône secure + nb de PII détectées
//   - pill de barre de titre : total de PII du poste, active pendant un traitement
//   - fenêtre de dialogue au lancement : explique extraction, OCR, NER/PII,
//     pseudonymisation, embeddings, indexation/audit — avec progression en direct
//   - réglages : profils machine (presets) pour NER, embeddings, OCR, lots,
//     concurrence — profil « Personnalisé » réglable manuellement
//
// Signatures suivant le contrat 1.5 (crates/opencode-plugin-spec/docs/api.md).
// Les chemins d'endpoints REST restent à aligner sur GET /openapi.json de la
// version de hacienda-engine utilisée (marqués « TODO endpoint » ci-dessous).

const plugin = require("@opencode/plugin");

const DEFAULT_BASE = "http://127.0.0.1:8787";
const MIRROR_ROOT = ".privacy/mirror";
const WATCHED_EXT = /\.(txt|md|markdown|pdf|docx|xlsx|pptx|csv|json|toml|yaml|yml|html|xml|eml)$/i;
const SKIP_DIR = /^\.privacy(\/|$)|^\.git(\/|$)|^node_modules(\/|$)/;
const WALK_DEPTH_MAX = 4;

// ─────────────────────────────────────────────────────────────────────────────
// Profils machine (presets) — mappent la puissance de la machine sur les
// réglages d'inférence transmis à hacienda à chaque traitement.
// TODO endpoint : les clés du bloc `engine` sont à aligner sur l'API réelle
// (ou sur la configuration serveur si le moteur lit ses modèles côté backend).
// ─────────────────────────────────────────────────────────────────────────────
const PROFILES = {
    minimal: {
        id: "minimal",
        label: "Portable (≤ 8 Go, CPU)",
        description: "Règles + validateurs uniquement, OCR désactivé, embeddings compacts, 1 file.",
        engine: { ocr: false, ner: "rules", nerThreshold: 0.6, embedding: "compact", batchSize: 8, concurrency: 1, topK: 5 },
    },
    standard: {
        id: "standard",
        label: "Standard (16 Go)",
        description: "NER neural local, OCR activé, embeddings base, 2 files.",
        engine: { ocr: true, ner: "neural", nerThreshold: 0.5, embedding: "base", batchSize: 16, concurrency: 2, topK: 8 },
    },
    performance: {
        id: "performance",
        label: "Station (32 Go+ / GPU)",
        description: "NER neural fin (seuil bas), OCR activé, embeddings large, 4 files.",
        engine: { ocr: true, ner: "neural", nerThreshold: 0.35, embedding: "large", batchSize: 32, concurrency: 4, topK: 12 },
    },
    custom: {
        id: "custom",
        label: "Personnalisé",
        description: "Réglages manuels, éditables dans Settings › Privacy.",
        engine: null, // construit à la volée depuis le store `custom`
    },
};
const CUSTOM_DEFAULTS = { ocr: true, ner: "neural", nerThreshold: 0.5, embedding: "base", batchSize: 16, concurrency: 2, topK: 8 };

// Les 6 étapes du pipeline, expliquées dans la fenêtre de dialogue.
const PIPELINE_STEPS = [
    { id: "extract", label: "Extraction", detail: "Le moteur Xberg détecte le type du fichier et extrait le texte (PDF, bureautique, e-mail, texte…). Rien ne quitte le poste." },
    { id: "ocr", label: "Conversion OCR", detail: "Si le profil l'active, les pages image sont passées en texte par OCR local avant détection. Sur le profil « Portable », cette étape est sautée." },
    { id: "ner", label: "Détection PII (NER + règles)", detail: "Règles, validateurs à checksum et NER neural local repèrent les entités (noms, e-mails, IBAN, identifiants…) au seuil du profil." },
    { id: "tokens", label: "Pseudonymisation", detail: "Chaque entité reçoit un token déterministe signé par la clé active ; la correspondance est écrite dans le vault local, une entrée d'audit par fragment." },
    { id: "embeddings", label: "Embeddings locaux", detail: "Le texte pseudonymisé est découpé en chunks puis plongé en vecteurs par le modèle du profil — la recherche reste efficace sans données réelles." },
    { id: "index", label: "Indexation & audit", detail: "Les chunks sont indexés dans la collection LanceDB du projet et l'empreinte d'audit (blake3) est vérifiée et journalisée." },
];

module.exports = plugin.defineWindow((ctx) => {
    const Http = ctx.GetService("Http");
    const Workspace = ctx.GetService("Workspace");
    const Toast = ctx.GetService("Toast");
    const Dialog = ctx.GetService("Dialog");
    const Secrets = ctx.GetService("Secrets");
    const Store = ctx.GetService("Store");

    // ─── État persistant (base de l'app, partagé entre fenêtres) ───
    // folders : { [dossier]: { enabled, files, pii, updatedAt, auditTip } }
    const foldersValue = Store.Value("folders", {});
    // profil actif : "minimal" | "standard" | "performance" | "custom"
    const profileValue = Store.Value("profile", "standard");
    // réglages manuels du profil personnalisé
    const customValue = Store.Value("custom", CUSTOM_DEFAULTS);
    // traitement en cours (éphémère, survit au hot-reload, jamais sur disque)
    const jobValue = Store.Memory("job", null);

    // signal maison : déclenche le rafraîchissement des contributions UI
    const uiTick = ctx.CreateSignal();
    function tick() { try { uiTick.Fire(); } catch (e) { /* hôte ancien */ } }

    // ─── Accès API hacienda (jeton dans le trousseau OS) ───

    let backendBase = DEFAULT_BASE; // modifiable via réglages (Dialog.PromptAsync)

    async function callApi(path, payload) {
        const token = await Secrets.GetAsync("hacienda-token");
        const res = await Http.FetchAsync({
            url: backendBase + path,
            method: "POST",
            json: payload,
            headers: token ? { authorization: "Bearer " + token } : {},
            timeout: 120,
        });
        if (!res.ok) throw new Error("hacienda HTTP " + res.status);
        return res.json;
    }

    // Réglages effectifs du profil actif (moteur d'inférence).
    function effectiveEngine() {
        const p = PROFILES[profileValue.Get()] || PROFILES.standard;
        return p.engine || { ...CUSTOM_DEFAULTS, ...customValue.Get() };
    }
    function profileLabel() {
        return (PROFILES[profileValue.Get()] || PROFILES.standard).label;
    }

    async function health() {
        const token = await Secrets.GetAsync("hacienda-token");
        const res = await Http.FetchAsync({
            url: backendBase + "/health", method: "GET", timeout: 5,
            headers: token ? { authorization: "Bearer " + token } : {},
        });
        return res.ok;
    }

    // ─── Moteur de traitement ───

    function isWatched(path) {
        return !SKIP_DIR.test(path) && WATCHED_EXT.test(path);
    }

    function mirrorPathFor(path) {
        const rel = Workspace.Relative(path, ".") || path;
        return MIRROR_ROOT + "/" + rel.split("/").join("__");
    }

    function folderState(dir) {
        const all = foldersValue.Get();
        if (!all[dir]) all[dir] = { enabled: false, files: 0, pii: 0, updatedAt: 0, auditTip: "" };
        return all[dir];
    }

    function updateFolder(dir, patch) {
        const all = { ...foldersValue.Get() };
        all[dir] = { ...folderState(dir), ...patch };
        foldersValue.Set(all);
        tick();
    }

    function totalPii() {
        const all = foldersValue.Get();
        return Object.keys(all).reduce((n, k) => n + (all[k].pii || 0), 0);
    }

    // Traite un fichier : renvoie le résultat API (counts) et écrit le miroir.
    async function processFile(path) {
        const read = await Workspace.ReadFileAsync(path);
        const text = typeof read === "string" ? read : (read && read.text) || "";
        const engine = effectiveEngine();
        // TODO endpoint : aligner le chemin et le bloc `engine` sur /openapi.json
        // (équivalent CLI : hacienda extract --mode pseudonymize --vault ./vault)
        const out = await callApi("/v1/extract", {
            text: text,
            mode: "pseudonymize",
            engine: engine,
        });
        await Workspace.WriteFileAsync(mirrorPathFor(path), out.redacted_text || "");
        return out || {};
    }

    // Walk récursif borné d'un dossier (ext filtrées, .privacy/.git ignorés).
    async function listFiles(dir, depth) {
        if (depth > WALK_DEPTH_MAX) return [];
        const entries = await Workspace.ListDirAsync(dir);
        const out = [];
        for (const e of entries || []) {
            if (SKIP_DIR.test(e.path)) continue;
            if (e.isDir) out.push(...await listFiles(e.path, depth + 1));
            else if (WATCHED_EXT.test(e.path)) out.push(e.path);
        }
        return out;
    }

    // ─── Dialogue « pipeline » : explique les étapes et suit la progression ───

    function newJob(folder, files) {
        jobValue.Set({
            folder: folder,
            total: files.length,
            done: 0,
            pii: 0,
            running: true,
            finishedAt: 0,
            steps: PIPELINE_STEPS.map((s) => ({ id: s.id, status: "pending", count: 0 })),
        });
        tick();
    }

    function advanceJob(entityCount) {
        const job = jobValue.Get();
        if (!job) return;
        job.done += 1;
        job.pii += entityCount || 0;
        const done = job.done, total = Math.max(job.total, 1);
        // Chaque fichier traverse tout le pipeline côté moteur : une étape
        // « s'allume » dès le premier fichier et passe « Terminé » à la fin.
        const isDone = done >= total;
        for (const s of job.steps) {
            s.status = s.id === "ocr" && !effectiveEngine().ocr ? "skipped" : (isDone ? "done" : "active");
            if (s.id === "ner" || s.id === "tokens") s.count = job.pii;
            if (s.id === "index" && isDone) s.count = job.done;
        }
        if (isDone) { job.running = false; job.finishedAt = Date.now(); }
        jobValue.Set({ ...job, steps: job.steps.map((s) => ({ ...s })) });
        tick();
    }

    function stepPill(st) {
        if (st.status === "active") return ui.loader({ size: 14 });
        if (st.status === "done") return ui.pill({ text: "Terminé", icon: "privacy-shield", tone: "success" });
        if (st.status === "skipped") return ui.pill({ text: "Sauté (profil)" });
        return ui.pill({ text: "En attente" });
    }

    function renderPipeline(view) {
        return view.Memo("pipeline", jobValue.Version(), () => {
            const job = jobValue.Get() || {
                folder: "", total: 0, done: 0, pii: 0, running: false,
                steps: PIPELINE_STEPS.map((s) => ({ id: s.id, status: "pending", count: 0 })),
            };
            const rows = PIPELINE_STEPS.map((def, i) => {
                const st = job.steps[i] || { status: "pending", count: 0 };
                const countTxt = st.count > 0
                    ? " — " + st.count + (i === PIPELINE_STEPS.length - 1 ? " fichiers" : " entités")
                    : "";
                return ui.col({ gap: 2 }, [
                    ui.row({ gap: 8, align: "center" }, [
                        ui.text((i + 1) + ". " + def.label + countTxt, {weight: "medium"}),
                        ui.spacer({}),
                        stepPill(st),
                    ]),
                    ui.text(def.detail, {size: 11, color: "text-muted", wrap: true}),
                ]);
            });
            const pct = job.total ? Math.round((job.done / job.total) * 100) : 0;
            return ui.col({ gap: 12 }, [
                ui.row({ gap: 10, align: "center" }, [
                    ui.text(job.running ? "Traitement de " + job.folder
                            : (job.done ? "Traitement terminé" : "Pipeline de pseudonymisation"), {weight: "semibold", size: 15,}),
                    ui.spacer({}),
                    job.running ? ui.loader({ size: 16 }) : ui.pill({ text: job.pii + " PII", icon: "privacy-shield", tone: "success" }),
                ]),
                ui.row({ gap: 8, align: "center" }, [
                    ui.progressCircle({ percentage: pct, size: 16 }),
                    ui.text(job.done + " / " + job.total + " fichiers (" + pct + " %)", {size: 12, color: "text-muted"}),
                ]),
                ui.divider({}),
                ...rows,
                ui.text("Profil : " + profileLabel() + " · backend : " + backendBase, {size: 11, color: "text-muted", wrap: true}),
                ui.row({ gap: 8 }, [
                    ui.button({ text: "Fermer", onPress: () => Dialog.Close() }),
                ]),
            ]);
        });
    }

    ctx.AddDialog({
        id: "process",
        title: "Pseudonymisation — étapes du traitement",
        size: "large",
        render: (view) => renderPipeline(view),
    });

    // ─── Dialogue « dossiers traités » (ouvert par la pill de titre) ───

    ctx.AddDialog({
        id: "status",
        title: "Privacy — dossiers traités",
        size: "large",
        render: (view) => view.Memo("status", String(foldersValue.Version()), () => {
            const all = foldersValue.Get();
            const keys = Object.keys(all);
            const rows = keys.map((k) => ui.row({ gap: 8, align: "center" }, [
                ui.icon("privacy-shield", { size: 14 }),
                ui.text(k, {truncate: true}),
                ui.spacer({}),
                ui.pill({ text: (all[k].pii || 0) + " PII", icon: "privacy-shield", tone: "success" }),
            ]));
            return ui.col({ gap: 10 }, [
                ...(rows.length ? rows : [ui.text("Aucun dossier traité pour l'instant.", {color: "text-muted", wrap: true})]),
                ui.button({ text: "Fermer", onPress: () => Dialog.Close() }),
            ]);
        }),
    });

    // ─── Traitement d'un dossier complet (avec dialogue d'étapes) ───

    let runningFolder = null;

    async function processFolder(root) {
        if (runningFolder) {
            Toast.Info("privacy", "Un traitement est déjà en cours", runningFolder);
            return;
        }
        if (!(await health())) {
            Toast.Error("privacy", "hacienda injoignable — traitement refusé",
                "Le plugin échoue fermé : aucun texte réel n'est envoyé sans backend.");
            return;
        }
        const files = await listFiles(root, 0);
        if (!files.length) {
            Toast.Info("privacy", "Rien à traiter", "Aucun fichier pris en charge dans " + root);
            return;
        }
        runningFolder = root;
        updateFolder(root, { enabled: true });
        newJob(root, files);
        Dialog.Open("process");
        let lastTip = "";
        let pii = 0;
        for (const f of files) {
            try {
                const out = await processFile(f);
                pii += out.entity_count || 0;
                if (out.audit_chain_tip) lastTip = out.audit_chain_tip;
                advanceJob(out.entity_count || 0);
            } catch (e) {
                // Échoue fermé : un fichier non traité n'écrit jamais de miroir.
                Toast.Error("privacy", "Échec sur " + f, String(e && e.message));
                advanceJob(0);
            }
        }
        updateFolder(root, {
            enabled: true, files: files.length, pii: pii,
            updatedAt: Date.now(), auditTip: lastTip,
        });
        runningFolder = null;
        Toast.Success("privacy", "Dossier pseudonymisé", pii + " entités · " + files.length + " fichiers · miroir " + MIRROR_ROOT);
    }

    // ─── Surveillance des fichiers (mirroir si le dossier est activé) ───

    let watchHandle = null;
    let mirrorBusy = false;

    function enabledRootFor(path) {
        const all = foldersValue.Get();
        return Object.keys(all)
            .filter((root) => all[root].enabled && (path === root || path.startsWith(root.endsWith("/") ? root : root + "/")))
            .sort((a, b) => b.length - a.length)[0] || null;
    }

    function startMirror() {
        watchHandle = Workspace.WatchPath(".");
        Workspace.FileChanged.Connect((path) => {
            if (!isWatched(path) || mirrorBusy) return;
            const root = enabledRootFor(path);
            if (!root) return; // dossier désactivé : aucun traitement automatique
            mirrorBusy = true;
            processFile(path)
                .then((out) => {
                    const st = folderState(root);
                    updateFolder(root, { pii: (st.pii || 0) + (out.entity_count || 0), updatedAt: Date.now() });
                    Toast.Info("privacy", "Miroir pseudonymisé : " + path, (out.entity_count || 0) + " entités");
                })
                .catch((e) => Toast.Error("privacy", "Miroir échoué : " + path, String(e && e.message)))
                .finally(() => { mirrorBusy = false; });
        });
    }

    // ─── Panneau « Privacy » : dossiers traités, icône secure, nb de PII ───

    ctx.AddPanel({
        id: "privacy",
        title: "Privacy",
        description: "Dossiers traités, PII détectées, profil machine",
        icon: "privacy-shield",
        render: (view, props) => {
            const version = [foldersValue.Version(), profileValue.Version(), jobValue.Version()].join(":");
            return view.Memo("panel", version, () => {
                const dir = props.directory || ".";
                const st = folderState(dir);
                const job = jobValue.Get();
                const busyHere = job && job.running && job.folder === dir;
                const all = foldersValue.Get();
                const otherRoots = Object.keys(all).filter((k) => k !== dir);
                return ui.col({ gap: 12 }, [
                    ui.row({ gap: 10, align: "center" }, [
                        ui.icon("privacy-shield", { size: 16 }),
                        ui.text(dir, {weight: "semibold", truncate: true}),
                        ui.spacer({}),
                        ui.switch({
                            checked: !!st.enabled,
                            onChange: (ev) => {
                                updateFolder(dir, { enabled: !!ev.checked });
                                Toast.Info("privacy",
                                    ev.checked ? "Traitement activé pour ce dossier" : "Traitement désactivé pour ce dossier",
                                    ev.checked ? "Les fichiers ouverts seront pseudonymisés dans le miroir."
                                        : "Aucun traitement automatique ne s'applique à ce dossier.");
                            },
                        }),
                    ]),
                    ui.row({ gap: 8, align: "center" }, [
                        ui.pill({ text: (st.pii || 0) + " PII", icon: "privacy-shield", tone: st.pii ? "success" : undefined }),
                        ui.pill({ text: (st.files || 0) + " fichiers" }),
                        ui.pill({ text: profileLabel(), tone: "accent" }),
                    ]),
                    ui.row({ gap: 8 }, [
                        ui.button({
                            text: "Traiter ce dossier",
                            icon: "privacy-shield",
                            loading: !!busyHere,
                            onPress: () => processFolder(dir),
                        }),
                        ui.button({ text: "Ouvrir le dialogue", variant: "outline", onPress: () => Dialog.Open("process") }),
                    ]),
                    ui.divider({}),
                    ...(otherRoots.length ? otherRoots.map((k) => ui.row({ gap: 8, align: "center" }, [
                        ui.icon("privacy-shield", { size: 13 }),
                        ui.text(k, {truncate: true}),
                        ui.spacer({}),
                        ui.pill({ text: (all[k].pii || 0) + " PII", tone: all[k].pii ? "success" : undefined }),
                        ui.switch({
                            checked: !!all[k].enabled,
                            onChange: (ev) => updateFolder(k, { enabled: !!ev.checked }),
                        }),
                    ])) : [ui.text("Aucun autre dossier connu. Activez le traitement puis lancez « Traiter ce dossier ».", {size: 11, color: "text-muted", wrap: true})]),
                ]);
            });
        },
    });

    // ─── Pill de barre de titre : total PII du poste, active en traitement ───

    ctx.AddTitlebarItem({
        id: "pii-total",
        show: () => {
            const job = jobValue.Get();
            const n = totalPii();
            if (!n && !(job && job.running)) return null;
            return {
                label: n + " PII",
                icon: "privacy-shield",
                title: "Privacy : total de PII pseudonymisées (tous dossiers)",
                busy: !!(job && job.running),
            };
        },
        run: () => Dialog.Open("status"),
    });

    // ─── Réglages : profil machine (presets), backend, dossiers ───

    const ENGINE_OPTIONS = {
        ner: [{ value: "rules", label: "Règles + validateurs (rapide)" }, { value: "neural", label: "NER neural local (fin)" }],
        nerThreshold: [{ value: "0.35", label: "0.35 — fin ( GPU )" }, { value: "0.5", label: "0.5 — équilibré" }, { value: "0.6", label: "0.6 — large (CPU)" }],
        embedding: [{ value: "compact", label: "Compact (≤ 8 Go)" }, { value: "base", label: "Base (16 Go)" }, { value: "large", label: "Large (32 Go+ / GPU)" }],
        batchSize: [{ value: "8", label: "8" }, { value: "16", label: "16" }, { value: "32", label: "32" }],
        concurrency: [{ value: "1", label: "1 file" }, { value: "2", label: "2 files" }, { value: "4", label: "4 files" }],
        topK: [{ value: "5", label: "5" }, { value: "8", label: "8" }, { value: "12", label: "12" }],
    };

    function engineRow(view, key, title, description) {
        const custom = profileValue.Get() === "custom";
        const engine = effectiveEngine();
        const opts = ENGINE_OPTIONS[key] || [];
        if (key === "ocr") {
            return ui.settingsRow({ id: "privacy.engine.ocr", title: title, description: description },
                ui.switch({
                    checked: !!engine.ocr, disabled: !custom,
                    onChange: (ev) => { if (custom) customValue.Set({ ...engine, ocr: !!ev.checked }); },
                }));
        }
        return ui.settingsRow({ id: "privacy.engine." + key, title: title, description: description },
            ui.select({
                value: String(engine[key]),
                options: opts,
                disabled: !custom,
                onChange: (ev) => { if (custom) customValue.Set({ ...engine, [key]: isNaN(Number(ev.value)) ? ev.value : Number(ev.value) }); },
            }));
    }

    ctx.AddSettingsPage({
        id: "privacy",
        title: "Privacy",
        description: "Pseudonymisation réversible locale — profil machine et dossiers traités",
        icon: "privacy-shield",
        entries: [
            { id: "privacy.profile", title: "Profil machine", description: "Presets NER / embeddings / OCR selon la puissance de la machine", keywords: "profil ner embeddings ocr performance" },
            { id: "privacy.engine", title: "Moteur d'inférence", description: "Réglages fins du profil personnalisé", keywords: "ner seuil embeddings lot concurrence" },
            { id: "privacy.folders", title: "Dossiers traités", description: "Activer ou désactiver le traitement par dossier", keywords: "dossier traiter activer pii" },
            { id: "privacy.backend", title: "Backend hacienda", description: "URL, jeton API, test de santé", keywords: "backend url jeton santé hacienda" },
        ],
        render: (view, props) => {
            const version = [foldersValue.Version(), profileValue.Version(), customValue.Version()].join(":");
            return view.Memo("settings", version, () => {
                const preset = PROFILES[profileValue.Get()] || PROFILES.standard;
                const all = foldersValue.Get();
                const isCustom = profileValue.Get() === "custom";
                return ui.col({ gap: 16 }, [
                    ui.settingsList({ title: "Profil machine" }, [
                        ui.settingsRow({ id: "privacy.profile", title: "Profil actif", description: preset.description },
                            ui.segmented({
                                value: profileValue.Get(),
                                items: [
                                    { id: "minimal", icon: "folder", label: PROFILES.minimal.label },
                                    { id: "standard", icon: "terminal", label: PROFILES.standard.label },
                                    { id: "performance", icon: "code", label: PROFILES.performance.label },
                                    { id: "custom", icon: "info", label: PROFILES.custom.label },
                                ],
                                onChange: (ev) => { profileValue.Set(ev.value); tick(); },
                            })),
                        ui.settingsRow({ id: "privacy.profile.detail", title: "Ce que fait ce profil",
                            description: "OCR " + (effectiveEngine().ocr ? "activé" : "désactivé")
                                + " · NER " + (effectiveEngine().ner === "neural" ? "neural (seuil " + effectiveEngine().nerThreshold + ")" : "règles")
                                + " · embeddings " + effectiveEngine().embedding
                                + " · lot " + effectiveEngine().batchSize
                                + " · " + effectiveEngine().concurrency + " file(s)" }),
                    ]),
                    ui.settingsList({ title: "Moteur d'inférence" + (isCustom ? "" : " (lecture seule — choisir « Personnalisé »)") }, [
                        engineRow(view, "ocr", "Conversion OCR", "Passe les pages image en texte avant détection (coût CPU élevé)."),
                        engineRow(view, "ner", "Détection NER", "Règles rapides ou modèle neural local."),
                        engineRow(view, "nerThreshold", "Seuil NER", "Plus bas = plus d'entités détectées (et plus de faux positifs)."),
                        engineRow(view, "embedding", "Modèle d'embeddings", "Dimension et vitesse du modèle local de vectorisation."),
                        engineRow(view, "batchSize", "Taille des lots", "Fichiers traités par lot d'inférence."),
                        engineRow(view, "concurrency", "Concurrence", "Nombre de files de traitement parallèles."),
                        engineRow(view, "topK", "Résultats de recherche (top_k)", "Nombre de chunks renvoyés par privacy_search."),
                    ]),
                    ui.settingsList({ title: "Dossiers traités" }, [
                        ...(Object.keys(all).length ? Object.keys(all).map((k) => ui.settingsRow({ id: "privacy.folders." + k, title: k,
                            description: (all[k].pii || 0) + " PII · " + (all[k].files || 0) + " fichiers" },
                            ui.switch({ checked: !!all[k].enabled, onChange: (ev) => updateFolder(k, { enabled: !!ev.checked }) })))
                            : [ui.settingsRow({ id: "privacy.folders.none", title: "Aucun dossier", description: "Le panneau Privacy des sessions enregistre les dossiers ici." })]),
                    ]),
                    ui.settingsList({ title: "Backend hacienda" }, [
                        ui.settingsRow({ id: "privacy.backend.url", title: "URL du backend", description: backendBase },
                            ui.button({ text: "Modifier", variant: "outline", onPress: async () => {
                                const v = await Dialog.PromptAsync({ title: "URL de hacienda", body: "http://127.0.0.1:8787", initial: backendBase });
                                if (v) { backendBase = v.replace(/\/$/, ""); Toast.Success("privacy", "URL mise à jour", backendBase); tick(); }
                            } })),
                        ui.settingsRow({ id: "privacy.backend.token", title: "Jeton API", description: "Stocké dans le trousseau OS (service Secrets), jamais en clair." },
                            ui.button({ text: "Définir", variant: "outline", onPress: async () => {
                                const v = await Dialog.PromptAsync({ title: "Jeton hacienda", body: "Jeton statique local (documents:process)" });
                                if (v) { await Secrets.SetAsync("hacienda-token", v); Toast.Success("privacy", "Jeton enregistré"); }
                            } })),
                        ui.settingsRow({ id: "privacy.backend.health", title: "Santé du backend", description: "Teste http://…/health ; le plugin échoue fermé si le backend est absent." },
                            ui.button({ text: "Tester", variant: "outline", onPress: async () => {
                                Toast.Info("privacy", (await health()) ? "Backend joignable" : "Backend injoignable — traitements refusés");
                            } })),
                    ]),
                ]);
            });
        },
    });

    // ─── Commandes ───

    function activeRoot() {
        try {
            const Composer = ctx.GetService("Composer");
            if (Composer.Active()) return Composer.Directory() || ".";
        } catch (e) { /* pas de session */ }
        return ".";
    }

    ctx.AddCommand({
        id: "toggle",
        title: "Privacy: activer / désactiver ce dossier",
        description: "Autorise ou interdit le traitement du dossier actif par le plugin.",
        run: async () => {
            const dir = activeRoot();
            const st = folderState(dir);
            updateFolder(dir, { enabled: !st.enabled });
            Toast.Info("privacy", st.enabled ? "Dossier désactivé" : "Dossier activé", dir);
        },
    });

    ctx.AddCommand({
        id: "process-folder",
        title: "Privacy: traiter ce dossier",
        description: "Extraction, OCR, NER/PII, pseudonymisation, embeddings, indexation — avec dialogue d'étapes.",
        run: async (input) => {
            const dir = input && input.trim() ? input.trim() : activeRoot();
            const ok = await Dialog.ConfirmAsync({
                title: "Traiter " + dir + " ?",
                body: "Pipeline local : extraction → OCR → NER/PII → pseudonymisation (vault) → embeddings → indexation/audit. Le miroir pseudonymisé sera écrit dans " + MIRROR_ROOT + ". Continuer ?",
            });
            if (ok) await processFolder(dir);
        },
    });

    ctx.AddCommand({
        id: "profile",
        title: "Privacy: choisir le profil machine",
        description: "Presets selon la puissance de la machine (NER, embeddings, OCR, lots).",
        run: async () => {
            const v = await Dialog.SelectAsync({
                title: "Profil machine",
                body: "Adapte NER, OCR, embeddings et la concurrence à votre matériel.",
                options: Object.keys(PROFILES).map((id) => ({ value: id, label: PROFILES[id].label })),
            });
            if (v) { profileValue.Set(v); Toast.Success("privacy", "Profil : " + PROFILES[v].label, PROFILES[v].description); }
        },
    });

    ctx.AddCommand({
        id: "send",
        title: "Privacy: pseudonymiser et envoyer",
        description: "Pseudonymise le texte du composer via hacienda puis remplit le composer avec le résultat.",
        bind: "mod+shift+p",
        run: async () => {
            const Composer = ctx.GetService("Composer");
            if (!Composer.Active()) return;
            const original = Composer.Text();
            if (!original) return;
            try {
                const out = await callApi("/v1/extract", { text: original, mode: "pseudonymize", engine: effectiveEngine() });
                Composer.SetText(out.redacted_text);
                Toast.Success("privacy:send", "Prompt pseudonymisé (" + (out.entity_count || 0) + " entités)",
                    "L'original reste local ; les tokens restent réversibles via privacy:reveal.");
            } catch (e) {
                Toast.Error("privacy:send", "hacienda injoignable — envoi bloqué", String(e && e.message));
            }
        },
    });

    ctx.AddCommand({
        id: "reveal",
        title: "Privacy: révéler un token",
        description: "Ré-identification explicite (capacité pii:reveal côté moteur, action journalisée).",
        run: async (input) => {
            const token = input && input.trim();
            if (!token) { Toast.Info("privacy:reveal", "Usage : /privacy:reveal <TOKEN>"); return; }
            const ok = await Dialog.ConfirmAsync({
                title: "Révéler ce token ?",
                body: "L'action est journalisée dans la chaîne d'audit de hacienda. Continuer ?",
            });
            if (!ok) return;
            try {
                // TODO endpoint : aligner sur l'API de révélation de votre version
                // (équivalent CLI : hacienda pii reveal <TOKEN> --format text)
                const out = await callApi("/v1/pii/reveal", { token: token });
                Toast.Success("privacy:reveal", "Token résolu", (out && (out.value || out.text)) || "");
            } catch (e) {
                Toast.Error("privacy:reveal", "Révélation refusée", String(e && e.message));
            }
        },
    });

    // ─── Outils MCP exposés à l'agent ───

    ctx.AddMcpTool({
        name: "search",
        description: "Recherche vectorielle dans le corpus pseudonymisé du projet (embeddings locaux LanceDB côté hacienda). Les résultats sont pseudonymisés.",
        inputSchema: {
            type: "object",
            properties: {
                query: { type: "string", description: "Requête en langage naturel." },
                top_k: { type: "integer", minimum: 1, maximum: 20 },
            },
            required: ["query"],
        },
        call: async (args) => {
            // TODO endpoint : aligner sur l'API RAG de votre version
            return callApi("/v1/collections/query", {
                query: args.query,
                top_k: args.top_k || effectiveEngine().topK,
            });
        },
    });

    ctx.AddMcpTool({
        name: "reveal",
        description: "Ré-identifie un token pseudonyme. Action explicite, confirmée par l'opérateur et journalisée dans la chaîne d'audit.",
        inputSchema: {
            type: "object",
            properties: { token: { type: "string" } },
            required: ["token"],
        },
        call: async (args) => {
            const ok = await Dialog.ConfirmAsync({
                title: "Révéler ce token ?",
                body: "Ré-identification journalisée (pii:reveal). Continuer ?",
            });
            if (!ok) return "Révélation annulée par l'opérateur.";
            const out = await callApi("/v1/pii/reveal", { token: args.token });
            return (out && (out.value || out.text)) || "";
        },
    });

    ctx.AddMcpTool({
        name: "status",
        description: "État du système privacy : profil machine actif, réglages d'inférence, dossiers traités avec nombre de PII détectées.",
        inputSchema: { type: "object", properties: {} },
        call: async () => ({
            backend: backendBase,
            profile: profileValue.Get(),
            engine: effectiveEngine(),
            folders: foldersValue.Get(),
            running: runningFolder || null,
        }),
    });

    // ─── Démarrage / nettoyage (hot-reload inclus) ───

    startMirror();
    health().then((ok) => {
        Toast.Info("privacy", "Plugin privacy actif",
            ok ? "Backend : " + backendBase + " · profil : " + profileLabel()
               : "Backend injoignable (" + backendBase + ") — traitements refusés (fail closed)");
    });

    return () => {
        if (watchHandle && watchHandle.Close) watchHandle.Close();
        watchHandle = null;
    };
});
