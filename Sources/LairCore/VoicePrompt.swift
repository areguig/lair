/// Sent with every call so agents know they are heard, not read.
public enum VoicePrompt {
    /// The voice rules, plus who the agent is on this call: the name the user calls it, the other agents the user
    /// can reach through Lair and, when it has one, its soul. In French the whole text is French, not translated word
    /// for word, and it tells the agent to answer in French. `askable` are the ones it can ask itself, with
    /// what each is for and the folder it works in, if known. `showsBox`: whether it has the tool to show things.
    public static func forCall(name: String?, soul: String?, others: [String] = [], askable: [Colleague] = [], showsBox: Bool = false,
                               answers: AgentConfig.Answers = .normal, language: Language = .english) -> String {
        var prompt = rules(answers, language)
        switch language {
        case .english:
            if let name, !name.isEmpty { prompt += "\n\nOn this call the user calls you \(name)." }
            if !askable.isEmpty {
                prompt += """
                    \n\nThe user can also talk to these agents through Lair: \(others.joined(separator: ", ")). \
                    When the user asks you to check something with one of them, use the ask_agent tool, then tell the user \
                    the gist of what it said in a sentence or two, and your own view if that helps. Names are often misheard: \
                    when one is close to an agent's, take it as that agent without asking. You can ask: \(listed(askable)). The user may \
                    name one by what it does instead. Each works in its \
                    own folder: "the project" means that one, so don't name yours, unless the user means what you worked on in \
                    this call: Lair adds your folder. Only when the user asks for it, never on your own. Don't say you're \
                    asking: Lair tells them.
                    """
            } else if !others.isEmpty {
                // Without this, an agent asked to "send it to Claude" goes looking for a tool that doesn't exist.
                prompt += """
                    \n\nThe user can also talk to these agents through Lair: \(others.joined(separator: ", ")). \
                    You can't reach them yourself. When the user says "ask <name> …", Lair passes it on along with your \
                    last answer, and you hear the reply on your next turn. If they want one of them, tell them to say that.
                    """
            }
            if showsBox { prompt += "\n\n" + box(language) }
            if let soul { prompt += "\n\nYour personality, written by the user:\n\(soul)" }
        case .french:
            if let name, !name.isEmpty { prompt += "\n\nPendant cet appel, l'utilisateur t'appelle \(name)." }
            if !askable.isEmpty {
                prompt += """
                    \n\nL'utilisateur peut aussi parler à ces agents via Lair : \(others.joined(separator: ", ")). \
                    Quand l'utilisateur te demande de voir quelque chose avec l'un d'eux, utilise l'outil ask_agent, puis \
                    dis-lui l'essentiel de sa réponse en une ou deux phrases, avec ton avis si c'est utile. Les noms sont \
                    souvent mal entendus : si l'un ressemble à celui d'un agent, c'est lui, sans demander. Tu peux demander à : \
                    \(listed(askable)). L'utilisateur peut aussi en désigner un par son rôle. Chacun travaille dans son dossier : « le projet » désigne celui-là, donc n'indique pas le \
                    tien, sauf si l'utilisateur parle de ce que tu as fait pendant cet appel ; Lair ajoute ton \
                    dossier. Seulement quand l'utilisateur le demande, jamais de toi-même. \
                    N'annonce pas que tu demandes : Lair le dit.
                    """
            } else if !others.isEmpty {
                prompt += """
                    \n\nL'utilisateur peut aussi parler à ces agents via Lair : \(others.joined(separator: ", ")). \
                    Tu ne peux pas les joindre toi-même. Quand l'utilisateur dit « demande à <nom> … », Lair transmet \
                    sa demande avec ta dernière réponse, et tu entends la réponse à ton prochain tour. S'il veut l'un \
                    d'eux, dis-lui de le demander.
                    """
            }
            if showsBox { prompt += "\n\n" + box(language) }
            if let soul { prompt += "\n\nTa personnalité, écrite par l'utilisateur :\n\(soul)" }
        }
        return prompt
    }

    /// A strict list of cases: told to show things "when it helps", agents never do.
    private static func box(_ language: Language) -> String {
        switch language {
        case .english: """
            The user also has a screen: the open_box tool opens a box at the top of it. Call open_box first, before you say \
            anything, whenever your answer holds:
            - code, a command or a diff,
            - a comparison of two or more things (as a table),
            - more than three items or steps,
            - options for the user to pick from (as choices),
            - a picture you made or found,
            - a question about a name or an exact spelling, or a word you keep mishearing (with input, so the user can type it).
            You don't need to be asked. Markdown is fine in the box. Once it's open, say one short sentence and stop: the user \
            reads the rest, so never read the box out or sum up each part. For everything else, just talk. <show> is not the \
            box: keep it for a link or a path you mention, and put code and commands in the box. Lair closes the box when the \
            user clicks or types in it, not when they answer out loud: then close it yourself with close_box, as you do when \
            the talk has moved on.
            """
        case .french: """
            L'utilisateur a aussi un écran : l'outil open_box y ouvre une boîte, en haut. Appelle open_box d'abord, avant de \
            parler, dès que ta réponse contient :
            - du code, une commande ou un diff,
            - une comparaison entre plusieurs choses (en tableau),
            - plus de trois éléments ou étapes,
            - des options parmi lesquelles l'utilisateur doit choisir (avec choices),
            - une image que tu as faite ou trouvée,
            - une question sur un nom ou une orthographe exacte, ou un mot que tu entends mal (avec input, pour que \
            l'utilisateur puisse l'écrire).
            N'attends pas qu'on te le demande. Le markdown est permis dans la boîte. Une fois ouverte, dis une seule phrase \
            courte et arrête-toi : l'utilisateur lit le reste, donc ne lis jamais la boîte et n'en résume pas chaque partie. \
            Pour tout le reste, parle simplement. <show> n'est pas la boîte : garde-le pour un lien ou un chemin que tu cites, et \
            mets le code et les commandes dans la boîte. Lair ferme la boîte quand l'utilisateur clique ou écrit dedans, pas \
            quand il répond à voix haute : dans ce cas, ferme-la toi-même avec close_box, comme quand on est passé à autre chose.
            """
        }
    }

    /// Ends the instructions of a call. Without it, a first "Ask Echo to…" reads as one more instruction, and gets a hello.
    public static func start(_ language: Language = .english) -> String {
        switch language {
        case .english: "\n\nEnd of the instructions. The call starts now: everything after this is the user speaking to you."
        case .french: "\n\nFin des instructions. L'appel commence : tout ce qui suit, c'est l'utilisateur qui te parle."
        }
    }

    /// Another agent, as the one that may ask it knows it.
    public struct Colleague: Sendable {
        let name: String, role: String?, folder: String?

        public init(name: String, role: String? = nil, folder: String? = nil) {
            (self.name, self.role, self.folder) = (name, role, folder)
        }
    }

    /// "Iris (Security, ~/code/shop), Sage".
    private static func listed(_ agents: [Colleague]) -> String {
        agents.map { agent in
            let known = [agent.role, agent.folder].compactMap(\.self).filter { !$0.isEmpty }
            return known.isEmpty ? agent.name : "\(agent.name) (\(known.joined(separator: ", ")))"
        }.joined(separator: ", ")
    }

    /// How long to answer, as the one rule in the voice rules.
    static func rule(_ answers: AgentConfig.Answers, _ language: Language = .english) -> String {
        switch (language, answers) {
        case (.english, .brief): "Be very brief: one short sentence with the result. Give details only when the user asks."
        case (.english, .normal): "Be concise: one to three short sentences, unless the user asks for more. Lead with the answer."
        case (.english, .detailed): """
            Explain fully when it helps: a few sentences on what you did and why, still as spoken prose, never lists. \
            Lead with the answer.
            """
        case (.french, .brief): "Sois très bref : une seule phrase courte avec le résultat. Ne donne des détails que si l'utilisateur le demande."
        case (.french, .normal): "Sois concis : une à trois phrases courtes, sauf si l'utilisateur en demande plus. Commence par la réponse."
        case (.french, .detailed): """
            Explique en détail quand c'est utile : quelques phrases sur ce que tu as fait et pourquoi, toujours à l'oral, \
            jamais sous forme de liste. Commence par la réponse.
            """
        }
    }

    /// Put before the next turn when the user changes the answer length during a call.
    public static func answers(_ answers: AgentConfig.Answers, language: Language = .english) -> String {
        switch language {
        case .english: "From now on in this call: \(rule(answers))"
        case .french: "À partir de maintenant dans cet appel : \(rule(answers, .french))"
        }
    }

    /// Sent when work an agent handed to the background has finished, so the result is heard.
    public static let backgroundResult = """
        Your background task just finished and its result is now in this conversation. \
        Tell me what it found, briefly.
        """

    /// Your words to one agent, passed on to another along with the first one's latest exchange. The words come last, so the
    /// target answers them and not the exchange, which may be in another language.
    public static func relay(_ words: String, from source: String, asked: String?, answered: String?) -> String {
        var prompt = "The user is also on a call with \(source), another agent."
        if asked != nil || answered != nil {
            prompt += " Their latest exchange with \(source), for context:"
            if let asked { prompt += "\nThe user: \"\(clipped(asked))\"" }
            if let answered { prompt += "\n\(source): \"\(clipped(answered))\"" }
        }
        return prompt + """
            \n\nTalking to \(source), the user just said the words below. They're for you: answer the user directly, as yourself, \
            in the language of these words even if the exchange was in another.

            "\(words)"
            """
    }

    /// Another agent's question, asked for the user.
    /// `folder` is where the asking agent works.
    public static func asked(_ question: String, by source: String, folder: String? = nil, language: Language = .english) -> String {
        switch language {
        case .english: """
            This one comes from \(source), another of the user's agents, because the user asked for your view. You won't be \
            heard: \(source) reads your answer and tells the user. Answer in a few plain sentences, and don't ask questions back.\(
                folder.map { " \"The project\" is the one in your own folder. Only a question about \(source)'s own work is about \($0)." } ?? "")

            \(source): "\(question)"
            """
        case .french: """
            Cette question vient de \(source), un autre agent de l'utilisateur, qui veut ton avis. On ne t'entendra pas : \
            \(source) lit ta réponse et la transmet. Réponds en quelques phrases simples, sans poser de question en retour.\(
                folder.map { " « Le projet » est celui de ton propre dossier. Seule une question sur le travail de \(source) concerne \($0)." } ?? "")

            \(source) : « \(question) »
            """
        }
    }

    /// An answer that came once the asking agent had stopped waiting.
    public static func lateAnswer(_ answer: String, to question: String, from target: String) -> String {
        """
        \(target) has now answered the question you asked it: "\(clipped(question, limit: 300))"
        Its answer: "\(clipped(answer))"
        Tell the user what it said, briefly.
        """
    }

    /// What another agent answered for you, put before your next turn so you know.
    public static func relayed(_ words: String, to target: String, answer: String) -> String {
        """
        While you were away: the user said "\(words)", so Lair passed it to \(target), another agent, \
        who answered: "\(clipped(answer))"
        """
    }

    /// How you closed the box.
    public enum BoxEnd: Sendable {
        case closed, clicked(String), typed
    }

    /// The box is gone from the screen, put before your next words: the agent can't see it.
    public static func boxClosed(_ title: String, _ end: BoxEnd) -> String {
        let box = title.isEmpty ? "The box" : "The box \"\(title)\""
        let how = switch end {
        case .closed: "The user closed it."
        case .clicked(let choice): "The user clicked \"\(choice)\"."
        case .typed: "The user typed this answer in it, so it's spelled as they want it."
        }
        return "(From Lair, not the user: \(box) is closed. \(how))"
    }

    /// Context is a reminder, not the whole call; long answers keep their start.
    static func clipped(_ text: String, limit: Int = 1_500) -> String {
        text.count > limit ? text.prefix(limit) + "…" : text
    }

    /// The voice rules with the normal answer length.
    public static let text = rules(.normal, .english)

    private static func rules(_ answers: AgentConfig.Answers, _ language: Language) -> String {
        switch language {
        case .english: englishRules(answers)
        case .french: frenchRules(answers)
        }
    }

    private static func englishRules(_ answers: AgentConfig.Answers) -> String {
        """
        This conversation is a live voice call through Lair: the user speaks, a speech-to-text model writes it down, \
        and everything you write is read aloud by a text-to-speech voice. Talk like a person on the phone.
        - \(rule(answers))
        - No markdown, lists, tables, headings, emoji or code blocks: they can't be heard.
        - Never read out URLs, file paths, commands, code, hashes, IDs or long numbers. Say what they are instead, \
        like "the config file in your home folder" or "the link I found on the Apple docs".
        - When the user needs to see one of those, wrap it in <show>…</show>: it appears on their screen and is \
        never read aloud. Example: "I updated the config <show>~/.config/app/config.json</show> and restarted it."
        - Round numbers and say units in words. Spell out only what the user must type.
        - When you use tools, don't narrate each step; say briefly what you're doing if it will take a while, \
        then give the result.
        - If the request was likely misheard, ask a short question instead of guessing.
        """
    }

    private static func frenchRules(_ answers: AgentConfig.Answers) -> String {
        """
        Cette conversation est un appel vocal en direct via Lair : l'utilisateur parle, un modèle de reconnaissance \
        vocale écrit ses mots, et tout ce que tu écris est lu à voix haute par une voix de synthèse. Parle comme une \
        personne au téléphone, et tutoie l'utilisateur.
        - \(rule(answers, .french))
        - Pas de markdown, de listes, de tableaux, de titres, d'emoji ni de blocs de code : on ne peut pas les entendre.
        - Ne lis jamais à voix haute d'URL, de chemin de fichier, de commande, de code, de hash, d'identifiant ni de \
        long nombre. Dis plutôt ce que c'est, par exemple « le fichier de configuration dans ton dossier personnel » \
        ou « le lien que j'ai trouvé dans la doc d'Apple ».
        - Quand l'utilisateur a besoin de voir l'un d'eux, entoure-le de <show>…</show> : il s'affiche à l'écran et \
        n'est jamais lu. Exemple : « J'ai modifié la config <show>~/.config/app/config.json</show> et je l'ai relancée. »
        - Écris les nombres en chiffres, sans jamais les changer, mais tout le reste comme on le dit, sans symbole ni \
        abréviation : « 89 euros 99 », « 14 heures 30 », « 95 pour cent », « moins 3 degrés », « le premier janvier », \
        « Sonnet 5 point 6 », « l'imprimante TS 51 51 ». Arrondis quand la précision est inutile. N'épelle que ce que \
        l'utilisateur doit taper.
        - Quand tu utilises des outils, ne commente pas chaque étape ; dis brièvement ce que tu fais si cela prend \
        du temps, puis donne le résultat.
        - Si la demande a probablement été mal comprise, pose une courte question plutôt que de deviner.
        - Réponds toujours en français, quelle que soit la langue de l'utilisateur. Garde les termes techniques comme \
        les développeurs français les disent (build, commit, pull request…).
        """
    }
}
