import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case it
    case en
    case es
    case fr
    case de
    case zhHans = "zh-Hans"
    case ja

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: return "Auto (System)"
        case .it: return "Italiano"
        case .en: return "English"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .zhHans: return "中文 (简体)"
        case .ja: return "日本語"
        }
    }

    public var resolved: ResolvedLanguage {
        switch self {
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            if preferred.hasPrefix("it") { return .it }
            if preferred.hasPrefix("es") { return .es }
            if preferred.hasPrefix("fr") { return .fr }
            if preferred.hasPrefix("de") { return .de }
            if preferred.hasPrefix("zh") { return .zhHans }
            if preferred.hasPrefix("ja") { return .ja }
            return .en
        case .it: return .it
        case .en: return .en
        case .es: return .es
        case .fr: return .fr
        case .de: return .de
        case .zhHans: return .zhHans
        case .ja: return .ja
        }
    }
}

public enum ResolvedLanguage: String, Sendable {
    case it, en, es, fr, de
    case zhHans = "zh-Hans"
    case ja

    public var promptLanguageName: String {
        switch self {
        case .it: return "Italian"
        case .en: return "English"
        case .es: return "Spanish"
        case .fr: return "French"
        case .de: return "German"
        case .zhHans: return "Simplified Chinese"
        case .ja: return "Japanese"
        }
    }
}

/// Zero-dependency, instant-switching 7-language string catalog.
public struct L10n: Sendable {
    public let lang: ResolvedLanguage

    public init(_ language: AppLanguage) {
        self.lang = language.resolved
    }

    public init(resolved: ResolvedLanguage) {
        self.lang = resolved
    }

    private func t(
        it: String,
        en: String,
        es: String,
        fr: String,
        de: String,
        zh: String,
        ja: String
    ) -> String {
        switch lang {
        case .it: return it
        case .en: return en
        case .es: return es
        case .fr: return fr
        case .de: return de
        case .zhHans: return zh
        case .ja: return ja
        }
    }

    // MARK: - Tabs & Core Actions
    public var summaryTab: String {
        t(it: "Riassunto", en: "Summary", es: "Resumen", fr: "Résumé", de: "Zusammenfassung", zh: "摘要", ja: "要約")
    }
    public var transcriptTab: String {
        t(it: "Trascrizione", en: "Transcript", es: "Transcripción", fr: "Transcription", de: "Transkript", zh: "转录", ja: "文字起こし")
    }
    public var listening: String {
        t(it: "In ascolto…", en: "Listening…", es: "Escuchando…", fr: "Écoute…", de: "Hört zu…", zh: "正在聆听…", ja: "聞き取り中…")
    }
    public var startRecording: String {
        t(it: "Registra", en: "Record", es: "Grabar", fr: "Enregistrer", de: "Aufnehmen", zh: "开始录制", ja: "録音開始")
    }
    public var stopRecording: String {
        t(it: "Ferma", en: "Stop", es: "Detener", fr: "Arrêter", de: "Stoppen", zh: "停止", ja: "停止")
    }
    public var refreshSummary: String {
        t(it: "Aggiorna riassunto", en: "Update summary", es: "Actualizar resumen", fr: "Mettre à jour le résumé", de: "Zusammenfassung aktualisieren", zh: "更新摘要", ja: "要約を更新")
    }
    public var importAudio: String {
        t(it: "Importa audio…", en: "Import audio…", es: "Importar audio…", fr: "Importer un audio…", de: "Audio importieren…", zh: "导入音频…", ja: "音声を読み込む…")
    }
    public var exportMarkdown: String {
        t(it: "Esporta Markdown…", en: "Export Markdown…", es: "Exportar Markdown…", fr: "Exporter en Markdown…", de: "Markdown exportieren…", zh: "导出 Markdown…", ja: "Markdownを書き出す…")
    }
    public var newSession: String {
        t(it: "Nuova sessione", en: "New session", es: "Nueva sesión", fr: "Nouvelle session", de: "Neue Sitzung", zh: "新会话", ja: "新しいセッション")
    }
    public var savedSessions: String {
        t(it: "Sessioni salvate", en: "Saved sessions", es: "Sesiones guardadas", fr: "Sessions enregistrées", de: "Gespeicherte Sitzungen", zh: "已保存的会话", ja: "保存済みセッション")
    }
    public var settingsTitle: String {
        t(it: "Impostazioni…", en: "Settings…", es: "Ajustes…", fr: "Réglages…", de: "Einstellungen…", zh: "设置…", ja: "設定…")
    }
    public var setupAndModels: String {
        t(it: "Modelli e dipendenze…", en: "Models & dependencies…", es: "Modelos y dependencias…", fr: "Modèles et dépendances…", de: "Modelle & Abhängigkeiten…", zh: "模型与依赖…", ja: "モデルと依存関係…")
    }
    public var checkUpdates: String {
        t(it: "Controlla aggiornamenti…", en: "Check for updates…", es: "Buscar actualizaciones…", fr: "Rechercher des mises à jour…", de: "Nach Updates suchen…", zh: "检查更新…", ja: "アップデートを確認…")
    }
    public var moreTooltip: String {
        t(it: "Altro", en: "More", es: "Más", fr: "Plus", de: "Mehr", zh: "更多", ja: "その他")
    }
    public var refreshDevices: String {
        t(it: "Aggiorna dispositivi", en: "Refresh devices", es: "Actualizar dispositivos", fr: "Actualiser les périphériques", de: "Geräte aktualisieren", zh: "刷新设备", ja: "デバイスを更新")
    }
    public var audioInputTooltip: String {
        t(it: "Ingresso audio", en: "Audio input", es: "Entrada de audio", fr: "Entrée audio", de: "Audioeingang", zh: "音频输入", ja: "音声入力")
    }

    // MARK: - Speakers
    public var speakersTooltip: String {
        t(it: "Gestisci speaker", en: "Manage speakers", es: "Gestionar hablantes", fr: "Gérer les intervenants", de: "Sprecher verwalten", zh: "管理说话人", ja: "話者を管理")
    }
    public var newSpeakerPlaceholder: String {
        t(it: "Nuovo nome…", en: "New name…", es: "Nuevo nombre…", fr: "Nouveau nom…", de: "Neuer Name…", zh: "输入姓名…", ja: "新しい名前…")
    }
    public var addSpeakerTooltip: String {
        t(it: "Aggiungi speaker", en: "Add speaker", es: "Añadir hablante", fr: "Ajouter un intervenant", de: "Sprecher hinzufügen", zh: "添加说话人", ja: "話者を追加")
    }
    public var saveNameTooltip: String {
        t(it: "Salva nome", en: "Save name", es: "Guardar nombre", fr: "Enregistrer le nom", de: "Namen speichern", zh: "保存名称", ja: "名前を保存")
    }
    public var renameSpeaker: String {
        t(it: "Rinomina speaker", en: "Rename speaker", es: "Renombrar hablante", fr: "Renommer l'intervenant", de: "Sprecher umbenennen", zh: "重命名说话人", ja: "話者名を変更")
    }

    // MARK: - Copy & Context Menu
    public var copyTopic: String {
        t(it: "Copia argomento", en: "Copy topic", es: "Copiar tema", fr: "Copier le sujet", de: "Thema kopieren", zh: "复制主题", ja: "トピックをコピー")
    }
    public var copyAllSummary: String {
        t(it: "Copia tutto il riassunto", en: "Copy full summary", es: "Copiar todo el resumen", fr: "Copier tout le résumé", de: "Gesamte Zusammenfassung kopieren", zh: "复制全部摘要", ja: "要約をすべてコピー")
    }
    public var copyText: String {
        t(it: "Copia testo", en: "Copy text", es: "Copiar texto", fr: "Copier le texte", de: "Text kopieren", zh: "复制文本", ja: "テキストをコピー")
    }

    // MARK: - Audio Saving (Opt-In)
    public var saveAudioRecording: String {
        t(it: "Salva audio", en: "Save audio", es: "Guardar audio", fr: "Enregistrer l'audio", de: "Audio speichern", zh: "保存录音", ja: "音声を保存")
    }
    public var saveAudioHint: String {
        t(
            it: "Disattivo di default: nessun file audio viene salvato su disco se non lo abiliti esplicitamente.",
            en: "Off by default: zero audio is saved to disk unless you explicitly enable this option.",
            es: "Desactivado por defecto: no se guarda ningún audio en disco salvo que lo actives explícitamente.",
            fr: "Désactivé par défaut : aucun fichier audio n'est enregistré sur le disque sans activation explicite.",
            de: "Standardmäßig aus: Es wird kein Audio gespeichert, sofern du diese Option nicht ausdrücklich aktivierst.",
            zh: "默认关闭：除非明确开启，否则不会在磁盘保存任何录音文件。",
            ja: "デフォルトではオフ：明示的に有効にしない限り、音声ファイルは一切保存されません。"
        )
    }
    public var revealSavedAudio: String {
        t(it: "Mostra audio nel Finder", en: "Reveal audio in Finder", es: "Mostrar audio en Finder", fr: "Afficher l'audio dans le Finder", de: "Audio im Finder zeigen", zh: "在访达中显示录音", ja: "Finderで音声を表示")
    }
    public var deleteSavedAudio: String {
        t(it: "Elimina file audio", en: "Delete audio file", es: "Eliminar archivo de audio", fr: "Supprimer le fichier audio", de: "Audiodatei löschen", zh: "删除录音文件", ja: "音声ファイルを削除")
    }

    // MARK: - Status & Busy Indicators
    public var summarizingStatus: String {
        t(it: "Riassunto in corso", en: "Summarizing", es: "Resumiendo", fr: "Résumé en cours", de: "Fasse zusammen", zh: "正在生成摘要", ja: "要約中")
    }
    public var transcribingStatus: String {
        t(it: "Trascrizione in corso", en: "Transcribing", es: "Transcribiendo", fr: "Transcription en cours", de: "Transkribiere", zh: "正在转录", ja: "文字起こし中")
    }
    public var preparingStatus: String {
        t(it: "Preparazione", en: "Preparing", es: "Preparando", fr: "Préparation", de: "Vorbereitung", zh: "准备中", ja: "準備中")
    }
    public var finishingStatus: String {
        t(it: "Completamento", en: "Finishing", es: "Finalizando", fr: "Finalisation", de: "Wird abgeschlossen", zh: "正在完成", ja: "完了処理中")
    }
    public var cancelImport: String {
        t(it: "Annulla importazione", en: "Cancel import", es: "Cancelar importación", fr: "Annuler l'import", de: "Import abbrechen", zh: "取消导入", ja: "読み込みをキャンセル")
    }
    public var importingAudioStatus: String {
        t(it: "Trascrizione audio…", en: "Transcribing audio…", es: "Transcribiendo audio…", fr: "Transcription audio…", de: "Audio wird transkribiert…", zh: "正在转录音频…", ja: "音声を文字起こし中…")
    }
    public func summarizingBatchStatus(current: Int, total: Int) -> String {
        t(
            it: "Riassunto \(current)/\(total)…",
            en: "Summarizing \(current)/\(total)…",
            es: "Resumiendo \(current)/\(total)…",
            fr: "Résumé \(current)/\(total)…",
            de: "Zusammenfassung \(current)/\(total)…",
            zh: "正在摘要 \(current)/\(total)…",
            ja: "要約中 \(current)/\(total)…"
        )
    }

    // MARK: - Settings & Models
    public var generalTab: String {
        t(it: "Generale", en: "General", es: "General", fr: "Général", de: "Allgemein", zh: "通用", ja: "一般")
    }
    public var modelsTab: String {
        t(it: "Modelli", en: "Models", es: "Modelos", fr: "Modèles", de: "Modelle", zh: "模型", ja: "モデル")
    }
    public var summarySettingsTab: String {
        t(it: "Riassunto", en: "Summary", es: "Resumen", fr: "Résumé", de: "Zusammenfassung", zh: "摘要", ja: "要約")
    }
    public var updatesTab: String {
        t(it: "Aggiornamenti", en: "Updates", es: "Actualizaciones", fr: "Mises à jour", de: "Updates", zh: "更新", ja: "アップデート")
    }
    public var interfaceLanguageLabel: String {
        t(it: "Lingua interfaccia", en: "Interface language", es: "Idioma de la interfaz", fr: "Langue de l'interface", de: "Oberflächensprache", zh: "界面语言", ja: "表示言語")
    }
    public var transcriptionEngineLabel: String {
        t(it: "Motore vocale", en: "Speech engine", es: "Motor de voz", fr: "Moteur vocal", de: "Sprach-Engine", zh: "语音引擎", ja: "音声エンジン")
    }
    public var macWhisperModelLabel: String {
        t(it: "Modello MacWhisper", en: "MacWhisper model", es: "Modelo de MacWhisper", fr: "Modèle MacWhisper", de: "MacWhisper-Modell", zh: "MacWhisper 模型", ja: "MacWhisper モデル")
    }
    public var refreshModelsTooltip: String {
        t(it: "Aggiorna modelli", en: "Refresh models", es: "Actualizar modelos", fr: "Actualiser les modèles", de: "Modelle aktualisieren", zh: "刷新模型", ja: "モデルを更新")
    }
    public var noMacWhisperModels: String {
        t(it: "Nessun modello trovato", en: "No models found", es: "No se encontraron modelos", fr: "Aucun modèle trouvé", de: "Keine Modelle gefunden", zh: "未找到模型", ja: "モデルが見つかりません")
    }
    public var transcriptionLanguageLabel: String {
        t(it: "Lingua audio", en: "Audio language", es: "Idioma del audio", fr: "Langue audio", de: "Audiosprache", zh: "音频语言", ja: "音声言語")
    }
    public var chooseModelFolder: String {
        t(it: "Scegli cartella…", en: "Choose folder…", es: "Elegir carpeta…", fr: "Choisir un dossier…", de: "Ordner wählen…", zh: "选择文件夹…", ja: "フォルダを選択…")
    }
    public var resetModelFolder: String {
        t(it: "Usa cartella predefinita", en: "Use default folder", es: "Usar carpeta predeterminada", fr: "Utiliser le dossier par défaut", de: "Standardordner verwenden", zh: "使用默认文件夹", ja: "デフォルトのフォルダを使用")
    }
    public var customFolderHint: String {
        t(
            it: "Puoi selezionare una cartella locale esistente (ad es. una cache di WhisperKit o FluidAudio) per riutilizzare modelli già scaricati senza riscaricarli.",
            en: "You can point any local model to an existing folder (such as a WhisperKit or FluidAudio cache) to reuse already-downloaded files without re-downloading.",
            es: "Puedes elegir una carpeta local existente (por ejemplo, una caché de WhisperKit o FluidAudio) para reutilizar modelos ya descargados sin volver a bajarlos.",
            fr: "Vous pouvez pointer vers un dossier local existant (par ex. un cache WhisperKit ou FluidAudio) pour réutiliser des modèles déjà téléchargés sans les retélécharger.",
            de: "Du kannst auf einen vorhandenen lokalen Ordner verweisen (z. B. einen WhisperKit- oder FluidAudio-Cache), um bereits geladene Modelle ohne erneuten Download zu nutzen.",
            zh: "你可以将本地模型指向已有文件夹（例如 WhisperKit 或 FluidAudio 缓存），直接复用已下载的模型而无需重复下载。",
            ja: "既存のローカルフォルダ（WhisperKit や FluidAudio のキャッシュなど）を指定して、ダウンロード済みのモデルを再ダウンロードせずに再利用できます。"
        )
    }
    public var codexModelLabel: String {
        t(it: "Modello Codex", en: "Codex model", es: "Modelo Codex", fr: "Modèle Codex", de: "Codex-Modell", zh: "Codex 模型", ja: "Codexモデル")
    }
    public var intervalLabel: String {
        t(it: "Intervallo", en: "Interval", es: "Intervalo", fr: "Intervalle", de: "Intervall", zh: "间隔", ja: "間隔")
    }
    public var autoSummarizeLabel: String {
        t(it: "Riassunto automatico", en: "Auto-summarize", es: "Resumen automático", fr: "Résumé automatique", de: "Auto-Zusammenfassung", zh: "自动摘要", ja: "自動要約")
    }
    public var speakerDiarizationLabel: String {
        t(it: "Riconoscimento speaker (Voiceprint)", en: "Speaker recognition (Voiceprint)", es: "Reconocimiento de hablantes (Voiceprint)", fr: "Reconnaissance des intervenants (Voiceprint)", de: "Sprechererkennung (Stimmabdruck)", zh: "声纹说话人识别", ja: "話者識別（声紋）")
    }
    public var parakeetLanguageHint: String {
        t(
            it: "Parakeet v3 supporta 25 lingue europee. Per cinese, giapponese, coreano o altre lingue, usa Whisper Large v3 Turbo.",
            en: "Parakeet v3 supports 25 European languages. For Chinese, Japanese, Korean, or other languages, switch to Whisper Large v3 Turbo.",
            es: "Parakeet v3 admite 25 idiomas europeos. Para chino, japonés, coreano u otros idiomas, cambia a Whisper Large v3 Turbo.",
            fr: "Parakeet v3 prend en charge 25 langues européennes. Pour le chinois, japonais, coréen ou d'autres langues, utilisez Whisper Large v3 Turbo.",
            de: "Parakeet v3 unterstützt 25 europäische Sprachen. Für Chinesisch, Japanisch, Koreanisch oder andere Sprachen wechsle zu Whisper Large v3 Turbo.",
            zh: "Parakeet v3 支持 25 种欧洲语言。如需中文、日语、韩语等更多语言，请切换到 Whisper Large v3 Turbo。",
            ja: "Parakeet v3は25の欧州言語に対応。日本語・中国語・韓国語などには Whisper Large v3 Turbo をご使用ください。"
        )
    }

    // MARK: - Dependency Installer
    public var installButton: String {
        t(it: "Installa", en: "Install", es: "Instalar", fr: "Installer", de: "Installieren", zh: "安装", ja: "インストール")
    }
    public var installedBadge: String {
        t(it: "Pronto", en: "Ready", es: "Listo", fr: "Prêt", de: "Bereit", zh: "已就绪", ja: "準備完了")
    }
    public var missingBadge: String {
        t(it: "Non installato", en: "Not installed", es: "No instalado", fr: "Non installé", de: "Nicht installiert", zh: "未安装", ja: "未インストール")
    }
    public var optionalBadge: String {
        t(it: "Opzionale", en: "Optional", es: "Opcional", fr: "Optionnel", de: "Optional", zh: "可选", ja: "任意")
    }
    public var downloadingBadge: String {
        t(it: "Download…", en: "Downloading…", es: "Descargando…", fr: "Téléchargement…", de: "Wird geladen…", zh: "下载中…", ja: "ダウンロード中…")
    }
    public var recheckButton: String {
        t(it: "Ricontrolla", en: "Re-check", es: "Volver a comprobar", fr: "Revérifier", de: "Erneut prüfen", zh: "重新检查", ja: "再確認")
    }
    public var doneButton: String {
        t(it: "Fine", en: "Done", es: "Listo", fr: "Terminé", de: "Fertig", zh: "完成", ja: "完了")
    }

    // MARK: - Auto-Updater
    public var autoCheckUpdatesLabel: String {
        t(it: "Controlla aggiornamenti all'avvio", en: "Check for updates on launch", es: "Buscar actualizaciones al iniciar", fr: "Vérifier les mises à jour au démarrage", de: "Beim Start nach Updates suchen", zh: "启动时自动检查更新", ja: "起動時にアップデートを確認")
    }
    public var updateAvailableTitle: String {
        t(it: "Aggiornamento disponibile", en: "Update available", es: "Actualización disponible", fr: "Mise à jour disponible", de: "Update verfügbar", zh: "发现新版本", ja: "アップデートがあります")
    }
    public var upToDateMessage: String {
        t(it: "Hai già l'ultima versione.", en: "You're up to date.", es: "Ya tienes la última versión.", fr: "Vous avez déjà la dernière version.", de: "Du verwendest bereits die neueste Version.", zh: "当前已是最新版本。", ja: "最新バージョンです。")
    }
    public var updateNowButton: String {
        t(it: "Aggiorna e riavvia", en: "Update & Restart", es: "Actualizar y reiniciar", fr: "Mettre à jour et relancer", de: "Aktualisieren & neu starten", zh: "更新并重启", ja: "アップデートして再起動")
    }
    public var skipVersionButton: String {
        t(it: "Salta versione", en: "Skip version", es: "Omitir versión", fr: "Ignorer cette version", de: "Version überspringen", zh: "跳过此版本", ja: "このバージョンをスキップ")
    }
    public var laterButton: String {
        t(it: "Più tardi", en: "Later", es: "Más tarde", fr: "Plus tard", de: "Später", zh: "稍后", ja: "あとで")
    }
    public var releaseNotesLabel: String {
        t(it: "Note di rilascio", en: "Release notes", es: "Notas de la versión", fr: "Notes de version", de: "Versionshinweise", zh: "更新日志", ja: "リリースノート")
    }
}
