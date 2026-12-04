import AppuntiLiveCore
import Foundation

extension L10n {
    private func viewText(_ it: String, _ en: String, _ es: String, _ fr: String, _ de: String, _ zh: String, _ ja: String) -> String {
        switch lang {
        case .it: it
        case .en: en
        case .es: es
        case .fr: fr
        case .de: de
        case .zhHans: zh
        case .ja: ja
        }
    }

    var sessionMenu: String {
        viewText("Sessione", "Session", "Sesión", "Session", "Sitzung", "会话", "セッション")
    }
    var dismissMessage: String {
        viewText("Chiudi messaggio", "Dismiss message", "Cerrar mensaje", "Fermer le message", "Meldung schließen", "关闭消息", "メッセージを閉じる")
    }
    var latestTranscript: String {
        viewText("Vai alla fine", "Jump to latest", "Ir al final", "Aller à la fin", "Zum Ende springen", "跳到最新内容", "最新の発言へ移動")
    }
    func numberedSpeaker(_ number: String) -> String {
        viewText("Speaker \(number)", "Speaker \(number)", "Hablante \(number)", "Intervenant \(number)", "Sprecher \(number)", "说话人 \(number)", "話者 \(number)")
    }
    func speakerLabel(id: String, fallback: String) -> String {
        guard id.hasPrefix("speaker-") else { return fallback }
        let number = String(id.dropFirst("speaker-".count))
        guard Int(number) != nil, fallback == "Speaker \(number)" else { return fallback }
        return numberedSpeaker(number)
    }
    var systemLanguage: String {
        viewText("Come il sistema", "System default", "Predeterminado del sistema", "Langue du système", "Systemsprache", "跟随系统", "システム設定に従う")
    }
    var autoLanguage: String {
        viewText("Rileva automaticamente", "Detect automatically", "Detectar automáticamente", "Détection automatique", "Automatisch erkennen", "自动检测", "自動検出")
    }
    var useWhisper: String {
        viewText("Usa Whisper Large v3 Turbo", "Use Whisper Large v3 Turbo", "Usar Whisper Large v3 Turbo", "Utiliser Whisper Large v3 Turbo", "Whisper Large v3 Turbo verwenden", "使用 Whisper Large v3 Turbo", "Whisper Large v3 Turbo を使用")
    }
    var macWhisperAudioHint: String {
        viewText(
            "La registrazione è disattivata di default. MacWhisper CLI usa file WAV temporanei durante la trascrizione in diretta.",
            "Saving a recording is off by default. MacWhisper CLI uses temporary WAV files during live transcription.",
            "El guardado de grabaciones está desactivado por defecto. MacWhisper CLI usa archivos WAV temporales durante la transcripción en directo.",
            "L’enregistrement est désactivé par défaut. MacWhisper CLI utilise des fichiers WAV temporaires pendant la transcription en direct.",
            "Aufnahmen werden standardmäßig nicht gespeichert. MacWhisper CLI verwendet bei der Live-Transkription temporäre WAV-Dateien.",
            "默认不保存录音。MacWhisper CLI 在实时转录时会使用临时 WAV 文件。",
            "録音の保存は既定でオフです。MacWhisper CLI はリアルタイムの文字起こしで一時 WAV ファイルを使用します。"
        )
    }
    var providerLabel: String {
        viewText("Provider", "Provider", "Proveedor", "Fournisseur", "Anbieter", "服务提供商", "プロバイダ")
    }
    func providerName(_ provider: SummaryProviderKind) -> String {
        switch provider {
        case .geminiAPI, .codexCLI: provider.displayName
        case .openAIAPI:
            viewText("OpenAI / API compatibile", "OpenAI / Compatible API", "OpenAI / API compatible", "OpenAI / API compatible", "OpenAI / kompatible API", "OpenAI / 兼容 API", "OpenAI / 互換 API")
        }
    }
    var modelLabel: String {
        viewText("Modello", "Model", "Modelo", "Modèle", "Modell", "模型", "モデル")
    }
    var baseURLLabel: String {
        viewText("URL di base", "Base URL", "URL base", "URL de base", "Basis-URL", "基础 URL", "ベース URL")
    }
    var apiKeyLabel: String {
        viewText("Chiave API", "API key", "Clave de API", "Clé API", "API-Schlüssel", "API 密钥", "API キー")
    }
    var saveButton: String {
        viewText("Salva", "Save", "Guardar", "Enregistrer", "Speichern", "保存", "保存")
    }
    var clearButton: String {
        viewText("Rimuovi", "Clear", "Borrar", "Effacer", "Entfernen", "清除", "削除")
    }
    var cancelButton: String {
        viewText("Annulla", "Cancel", "Cancelar", "Annuler", "Abbrechen", "取消", "キャンセル")
    }
    var keychainSaved: String {
        viewText("Salvata nel Portachiavi", "Saved in Keychain", "Guardada en el llavero", "Enregistrée dans le trousseau", "Im Schlüsselbund gespeichert", "已存入钥匙串", "キーチェーンに保存済み")
    }
    var keychainMissing: String {
        viewText("Nessuna chiave salvata", "No key saved", "No hay ninguna clave guardada", "Aucune clé enregistrée", "Kein Schlüssel gespeichert", "尚未保存密钥", "キー未保存")
    }
    var openAIStudio: String {
        viewText("Apri Google AI Studio", "Open Google AI Studio", "Abrir Google AI Studio", "Ouvrir Google AI Studio", "Google AI Studio öffnen", "打开 Google AI Studio", "Google AI Studio を開く")
    }
    var geminiGuide: String {
        viewText(
            "1. Accedi a Google AI Studio e crea una chiave API Gemini.\n2. Incollala qui e premi Salva per conservarla nel Portachiavi.",
            "1. Sign in to Google AI Studio and create a Gemini API key.\n2. Paste it here and click Save to store it in Keychain.",
            "1. Inicia sesión en Google AI Studio y crea una clave de API de Gemini.\n2. Pégala aquí y pulsa Guardar para guardarla en el llavero.",
            "1. Connectez-vous à Google AI Studio et créez une clé API Gemini.\n2. Collez-la ici et cliquez sur Enregistrer pour la conserver dans le trousseau.",
            "1. Melde dich bei Google AI Studio an und erstelle einen Gemini-API-Schlüssel.\n2. Füge ihn hier ein und klicke auf Speichern, um ihn im Schlüsselbund abzulegen.",
            "1. 登录 Google AI Studio 并创建 Gemini API 密钥。\n2. 将密钥粘贴到此处，点击“保存”存入钥匙串。",
            "1. Google AI Studio にログインし、Gemini API キーを作成します。\n2. ここに貼り付けて「保存」をクリックし、キーチェーンに保存します。"
        )
    }
    var codexGuide: String {
        viewText(
            "Installa Codex, quindi premi Accedi con ChatGPT. Completa l’accesso e torna qui per ricontrollare.",
            "Install Codex, then click Sign in with ChatGPT. Complete sign-in and return here to re-check.",
            "Instala Codex y pulsa Iniciar sesión con ChatGPT. Completa el inicio de sesión y vuelve aquí para volver a comprobar.",
            "Installez Codex, puis cliquez sur Se connecter avec ChatGPT. Terminez la connexion et revenez ici pour revérifier.",
            "Installiere Codex und klicke auf Mit ChatGPT anmelden. Schließe die Anmeldung ab und prüfe den Status hier erneut.",
            "安装 Codex，然后点击“使用 ChatGPT 登录”。完成登录后返回此处重新检查。",
            "Codex をインストールし、「ChatGPT でログイン」をクリックします。ログインを完了したら、ここに戻って再確認してください。"
        )
    }
    var openAIGuide: String {
        viewText(
            "Crea una chiave nella dashboard del tuo provider. Imposta il modello e, per un’API compatibile, l’URL di base fornito dal servizio. Incolla la chiave e premi Salva.",
            "Create a key in your provider’s dashboard. Enter the model and, for a compatible API, its base URL. Paste the key and click Save.",
            "Crea una clave en el panel de tu proveedor. Indica el modelo y, si usas una API compatible, su URL base. Pega la clave y pulsa Guardar.",
            "Créez une clé dans le tableau de bord de votre fournisseur. Saisissez le modèle et, pour une API compatible, son URL de base. Collez la clé et cliquez sur Enregistrer.",
            "Erstelle im Dashboard deines Anbieters einen Schlüssel. Gib das Modell und bei einer kompatiblen API deren Basis-URL ein. Füge den Schlüssel ein und klicke auf Speichern.",
            "在服务商的控制台创建密钥。填写模型名称，使用兼容 API 时请填写其基础 URL。粘贴密钥并点击“保存”。",
            "プロバイダの管理画面でキーを作成します。モデルを入力し、互換 API を使う場合はベース URL も入力してください。キーを貼り付けて「保存」をクリックします。"
        )
    }
    var installCodex: String {
        viewText("Installa Codex", "Install Codex", "Instalar Codex", "Installer Codex", "Codex installieren", "安装 Codex", "Codex をインストール")
    }
    var signInWithChatGPT: String {
        viewText("Accedi con ChatGPT", "Sign in with ChatGPT", "Iniciar sesión con ChatGPT", "Se connecter avec ChatGPT", "Mit ChatGPT anmelden", "使用 ChatGPT 登录", "ChatGPT でログイン")
    }
    var signInRequired: String {
        viewText("Accesso richiesto", "Sign-in required", "Inicio de sesión necesario", "Connexion requise", "Anmeldung erforderlich", "需要登录", "ログインが必要です")
    }
    var checkingStatus: String {
        viewText("Verifica in corso…", "Checking…", "Comprobando…", "Vérification…", "Wird geprüft…", "正在检查…", "確認中…")
    }
    var failedStatus: String {
        viewText("Operazione non riuscita", "Operation failed", "Error en la operación", "Échec de l’opération", "Vorgang fehlgeschlagen", "操作失败", "操作に失敗しました")
    }
    var installingStatus: String {
        viewText("Installazione…", "Installing…", "Instalando…", "Installation…", "Wird installiert…", "正在安装…", "インストール中…")
    }
    var installedVersionLabel: String {
        viewText("Versione installata", "Installed version", "Versión instalada", "Version installée", "Installierte Version", "已安装版本", "インストール済みのバージョン")
    }
    var githubRepositoryLabel: String {
        viewText("Repository GitHub", "GitHub repository", "Repositorio de GitHub", "Dépôt GitHub", "GitHub-Repository", "GitHub 仓库", "GitHub リポジトリ")
    }
    var checkUpdatesNow: String {
        viewText("Controlla ora", "Check for updates now", "Buscar actualizaciones ahora", "Vérifier maintenant", "Jetzt nach Updates suchen", "立即检查更新", "今すぐアップデートを確認")
    }
    var openReleasePage: String {
        viewText("Apri pagina del rilascio", "Open Release Page", "Abrir página de la versión", "Ouvrir la page de la version", "Release-Seite öffnen", "打开发行页面", "リリースページを開く")
    }
    var noReleaseNotes: String {
        viewText("Nessuna nota per questa versione.", "No release notes for this version.", "No hay notas para esta versión.", "Aucune note pour cette version.", "Keine Hinweise zu dieser Version vorhanden.", "此版本没有更新日志。", "このバージョンのリリースノートはありません。")
    }
    var setupWelcome: String {
        viewText("Benvenuto in AppuntiLive", "Welcome to AppuntiLive", "Te damos la bienvenida a AppuntiLive", "Bienvenue dans AppuntiLive", "Willkommen bei AppuntiLive", "欢迎使用 AppuntiLive", "AppuntiLive へようこそ")
    }
    var setupSpeechGuide: String {
        viewText(
            "Scarica Parakeet v3 (circa 480 MB) per 25 lingue europee o Whisper Large v3 Turbo (circa 630 MB) per 99 lingue, tra cui cinese e giapponese. Scarica il modello Voiceprint (circa 60 MB) per distinguere chi parla.",
            "Download Parakeet v3 (about 480 MB) for 25 European languages, or Whisper Large v3 Turbo (about 630 MB) for 99 languages including Chinese and Japanese. Download the Voiceprint model (about 60 MB) to identify speakers.",
            "Descarga Parakeet v3 (unos 480 MB) para 25 idiomas europeos o Whisper Large v3 Turbo (unos 630 MB) para 99 idiomas, entre ellos chino y japonés. Descarga el modelo Voiceprint (unos 60 MB) para distinguir a los hablantes.",
            "Téléchargez Parakeet v3 (environ 480 Mo) pour 25 langues européennes ou Whisper Large v3 Turbo (environ 630 Mo) pour 99 langues, dont le chinois et le japonais. Téléchargez le modèle Voiceprint (environ 60 Mo) pour distinguer les intervenants.",
            "Lade Parakeet v3 (ca. 480 MB) für 25 europäische Sprachen oder Whisper Large v3 Turbo (ca. 630 MB) für 99 Sprachen wie Chinesisch und Japanisch. Das Stimmabdruckmodell (ca. 60 MB) unterscheidet Sprecher.",
            "下载 Parakeet v3（约 480 MB）可识别 25 种欧洲语言，或下载 Whisper Large v3 Turbo（约 630 MB）以识别包括中文和日语在内的 99 种语言。下载声纹模型（约 60 MB）可区分说话人。",
            "欧州の25言語には Parakeet v3（約480 MB）、日本語・中国語を含む99言語には Whisper Large v3 Turbo（約630 MB）をダウンロードしてください。話者を識別するには声紋モデル（約60 MB）もダウンロードしてください。"
        )
    }
    var liveSummaries: String {
        viewText("Riassunti IA in diretta", "Live AI summaries", "Resúmenes en directo con IA", "Résumés IA en direct", "KI-Live-Zusammenfassungen", "实时 AI 摘要", "リアルタイム AI 要約")
    }
    var transcriptionOnly: String {
        viewText("Solo trascrizione", "Transcription only", "Solo transcripción", "Transcription seule", "Nur Transkription", "仅转录", "文字起こしのみ")
    }
    var summaryDataHint: String {
        viewText(
            "I riassunti inviano il testo della trascrizione al provider selezionato. Puoi usare la sola trascrizione locale.",
            "Summaries send transcript text to the selected provider. You can use local transcription on its own.",
            "Los resúmenes envían el texto transcrito al proveedor seleccionado. Puedes usar solo la transcripción local.",
            "Les résumés envoient le texte transcrit au fournisseur choisi. Vous pouvez utiliser la transcription locale seule.",
            "Für Zusammenfassungen wird der transkribierte Text an den gewählten Anbieter gesendet. Die lokale Transkription ist auch allein nutzbar.",
            "生成摘要时会将转录文本发送给所选服务商。你也可以仅使用本地转录。",
            "要約を生成すると、文字起こしテキストが選択したプロバイダに送信されます。ローカルの文字起こしだけでも使用できます。"
        )
    }
    var blackHoleHint: String {
        viewText(
            "Invia l’uscita della chiamata a BlackHole e seleziona BlackHole 2ch in AppuntiLive. Per includere il microfono, unisci il microfono e BlackHole in un dispositivo aggregato in Configurazione MIDI Audio.",
            "Route the call output to BlackHole and select BlackHole 2ch in AppuntiLive. To include your microphone, combine it with BlackHole in an Aggregate Device in Audio MIDI Setup.",
            "Envía la salida de la llamada a BlackHole y selecciona BlackHole 2ch en AppuntiLive. Para incluir el micrófono, combínalo con BlackHole en un dispositivo agregado en Configuración de Audio MIDI.",
            "Acheminez la sortie de l’appel vers BlackHole et sélectionnez BlackHole 2ch dans AppuntiLive. Pour inclure le micro, combinez-le avec BlackHole dans un périphérique agrégé dans Configuration audio et MIDI.",
            "Leite die Anrufausgabe an BlackHole und wähle BlackHole 2ch in AppuntiLive aus. Für das Mikrofon kombiniere es mit BlackHole in einem Hauptgerät im Audio-MIDI-Setup.",
            "将通话输出路由到 BlackHole，并在 AppuntiLive 中选择 BlackHole 2ch。若要同时收录麦克风，请在“音频 MIDI 设置”中将麦克风与 BlackHole 组合为聚合设备。",
            "通話の出力を BlackHole に送り、AppuntiLive で BlackHole 2ch を選択します。マイクも使う場合は、「Audio MIDI 設定」の機器セットでマイクと BlackHole を組み合わせてください。"
        )
    }

    var callAudioSection: String {
        viewText("Audio delle chiamate", "Call audio", "Audio de llamadas", "Audio des appels", "Anruf-Audio", "通话音频", "通話音声")
    }

    func codexModelName(_ model: CodexModelOption) -> String {
        switch model {
        case .gpt6Luna:
            viewText("GPT-6 Luna (veloce)", "GPT-6 Luna (fast)", "GPT-6 Luna (rápido)", "GPT-6 Luna (rapide)", "GPT-6 Luna (schnell)", "GPT-6 Luna（快速）", "GPT-6 Luna（高速）")
        case .gpt62Sol:
            model.displayName
        }
    }

    func engineName(_ engine: SpeechEngineKind) -> String {
        switch engine {
        case .parakeetV3, .whisperLargeV3Turbo: engine.displayName
        case .macWhisperCLI: "\(engine.shortName) (\(optionalBadge))"
        }
    }

    func dependencyName(_ id: DependencyID) -> String {
        switch id {
        case .parakeetV3: "Nvidia Parakeet v3"
        case .whisperLargeV3Turbo: "Whisper Large v3 Turbo"
        case .speakerDiarizer: speakerDiarizationLabel
        case .codexCLI: SummaryProviderKind.codexCLI.displayName
        case .blackHole2ch: "BlackHole 2ch (\(optionalBadge))"
        }
    }
}
