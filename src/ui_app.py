# src/ui_app.py
"""Interface graphique (CustomTkinter) d'APEX, Assistant PBI d'Export et d'eXpertise.

Deux écrans :
- Accueil : lancer un nouvel export, ou rouvrir un export déjà réalisé ;
  mode d'emploi toujours visible.
- Export : chiffres clés, prompts (copie du prompt, puis des fichiers à joindre),
  fichiers produits, Resume.md.
"""

import os
import threading
import customtkinter as ctk
from tkinter import filedialog, messagebox

from ui_catalogue import CATALOGUE_PROMPTS
import ui_backend as backend

ctk.set_appearance_mode("System")
ctk.set_default_color_theme("blue")

# Palette sobre : une seule couleur d'accent, le reste en gris (clair, sombre).
ACCENT = ("#1F6AA5", "#1F6AA5")
ACCENT_SURVOL = ("#18537F", "#144870")
CARTE = ("gray95", "gray17")
CARTE_ONGLET = ("gray97", "gray22")  # carte posée dans un onglet (fond déjà gris)
TEXTE_SECONDAIRE = ("gray40", "gray65")
OK = ("#1E7B4A", "#4CAF7A")
ALERTE = ("#9A6700", "#E0B050")

CATEGORIES = ["Tous", "Audit & Qualité", "Optimisation", "Documentation", "Migration & Suivi", "Assistant"]

AIDE = [
    ("1. Ouvrir le rapport",
     "Ouvrez le rapport dans Power BI Desktop (un seul rapport ouvert à la fois)."),
    ("2. Lancer l'export",
     "Cliquez sur « Lancer l'export ». Comptez 1 à 5 minutes selon la taille du modèle. "
     "Rien n'est modifié dans le rapport."),
    ("3. Choisir un prompt",
     "Commencez par le n° 1, « Diagnostic express » : il indique par quoi commencer."),
    ("4. Coller dans l'assistant",
     "« Copier le prompt », puis Ctrl+V dans une nouvelle conversation. "
     "« Copier les fichiers », puis Ctrl+V dans la même conversation, et envoyez."),
]

BON_A_SAVOIR = (
    "Un export déjà réalisé se rouvre sans relancer Power BI Desktop.\n"
    "Les fichiers restent sur votre poste : seuls ceux que vous collez sont envoyés à l'assistant.\n"
    "Avant de supprimer un objet, vérifiez-le dans Power BI Desktop."
)


def police(taille=13, gras=False):
    return ctk.CTkFont(family="Segoe UI", size=taille, weight="bold" if gras else "normal")


def bouton_secondaire(parent, texte, commande, largeur=0):
    options = {"width": largeur} if largeur else {}
    return ctk.CTkButton(parent, text=texte, command=commande, height=32, font=police(13),
                         fg_color="transparent", border_width=1, border_color=("gray70", "gray40"),
                         text_color=("gray10", "gray90"), hover_color=("gray85", "gray25"), **options)


def bouton_principal(parent, texte, commande, largeur=0, hauteur=32):
    options = {"width": largeur} if largeur else {}
    return ctk.CTkButton(parent, text=texte, command=commande, height=hauteur, font=police(13, True),
                         fg_color=ACCENT, hover_color=ACCENT_SURVOL, **options)


class ApexApp(ctk.CTk):
    def __init__(self):
        super().__init__()

        self.title("APEX - Assistant PBI d'Export et d'eXpertise")
        hauteur = min(760, self.winfo_screenheight() - 110)  # jamais sous la barre des tâches
        self.geometry(f"1100x{hauteur}+40+20")
        self.minsize(960, 600)

        self.dossier_export_actif = ""
        self.filtre_categorie = ctk.StringVar(value="Tous")
        self.resume_data = {}
        self.fichiers_presents = []

        self.main_container = ctk.CTkFrame(self, fg_color="transparent")
        self.main_container.pack(fill="both", expand=True, padx=24, pady=18)

        self.construire_ecran_accueil()

    def vider(self):
        for w in self.main_container.winfo_children():
            w.destroy()

    # =========================================================================
    # ÉCRAN 1 : ACCUEIL
    # =========================================================================
    def construire_ecran_accueil(self):
        self.vider()

        titre = ctk.CTkFrame(self.main_container, fg_color="transparent")
        titre.pack(anchor="w")
        ctk.CTkLabel(titre, text="APEX", font=police(24, True)).pack(side="left")
        ctk.CTkLabel(titre, text=f"Assistant PBI d'Export et d'eXpertise · v{backend.VERSION}", font=police(13),
                     text_color=TEXTE_SECONDAIRE).pack(side="left", padx=(10, 0), pady=(6, 0))
        ctk.CTkLabel(
            self.main_container,
            text="Exporte la description complète d'un rapport Power BI (tables, mesures, pages, visuels) "
                 "et prépare des prompts prêts à coller dans votre assistant.",
            font=police(13), text_color=TEXTE_SECONDAIRE, wraplength=1000, justify="left"
        ).pack(anchor="w", pady=(2, 16))

        corps = ctk.CTkFrame(self.main_container, fg_color="transparent")
        corps.pack(fill="both", expand=True)
        corps.grid_columnconfigure(0, weight=3, uniform="col")
        corps.grid_columnconfigure(1, weight=2, uniform="col")
        corps.grid_rowconfigure(1, weight=1)

        # --- Nouvel export ---------------------------------------------------
        nouvel = ctk.CTkFrame(corps, corner_radius=8, fg_color=CARTE)
        nouvel.grid(row=0, column=0, sticky="nsew", padx=(0, 12), pady=(0, 12))

        ctk.CTkLabel(nouvel, text="Nouvel export", font=police(16, True)).pack(anchor="w", padx=18, pady=(14, 2))
        ctk.CTkLabel(nouvel, text="Le rapport doit être ouvert dans Power BI Desktop.",
                     font=police(13), text_color=TEXTE_SECONDAIRE).pack(anchor="w", padx=18)

        ligne = ctk.CTkFrame(nouvel, fg_color="transparent")
        ligne.pack(fill="x", padx=18, pady=(12, 4))
        self.btn_lancer = bouton_principal(ligne, "Lancer l'export", self.demarrer_extraction, largeur=180, hauteur=38)
        self.btn_lancer.pack(side="left")
        self.lbl_statut = ctk.CTkLabel(ligne, text="", font=police(12), text_color=TEXTE_SECONDAIRE)
        self.lbl_statut.pack(side="left", padx=14)

        # Barre affichée seulement pendant l'export.
        self.progressbar = ctk.CTkProgressBar(nouvel, height=6, mode="indeterminate", progress_color=ACCENT)
        ctk.CTkFrame(nouvel, fg_color="transparent", height=10).pack()

        # --- Exports existants -----------------------------------------------
        existants = ctk.CTkFrame(corps, corner_radius=8, fg_color=CARTE)
        existants.grid(row=1, column=0, sticky="nsew", padx=(0, 12))

        ctk.CTkLabel(existants, text="Rouvrir un export", font=police(16, True)).pack(anchor="w", padx=18, pady=(14, 2))
        ctk.CTkLabel(existants, text="Sans relancer Power BI Desktop : les prompts utilisent les fichiers déjà produits.",
                     font=police(13), text_color=TEXTE_SECONDAIRE).pack(anchor="w", padx=18, pady=(0, 8))

        liste = ctk.CTkScrollableFrame(existants, fg_color="transparent", height=180)
        liste.pack(fill="both", expand=True, padx=10)

        exports = backend.lister_exports()
        if not exports:
            ctk.CTkLabel(liste, text="Aucun export trouvé pour l'instant.", font=police(13),
                         text_color=TEXTE_SECONDAIRE).pack(anchor="w", padx=8, pady=6)
        for e in exports:
            r = ctk.CTkFrame(liste, fg_color="transparent")
            r.pack(fill="x", pady=2)
            ctk.CTkLabel(r, text=e["nom"], font=police(13, True), anchor="w").pack(side="left", padx=(8, 10))
            ctk.CTkLabel(r, text=e["date"], font=police(12), text_color=TEXTE_SECONDAIRE).pack(side="left")
            bouton_secondaire(r, "Ouvrir", lambda d=e["dossier"]: self.charger_dossier(d), largeur=80).pack(side="right", padx=8)

        bas = ctk.CTkFrame(existants, fg_color="transparent")
        bas.pack(fill="x", padx=18, pady=(8, 14))
        bouton_secondaire(bas, "Choisir un autre dossier…", self.choisir_dossier).pack(side="left")
        bouton_secondaire(bas, "Afficher le dossier des exports", self.ouvrir_dossier_exports).pack(side="left", padx=8)

        # --- Mode d'emploi ---------------------------------------------------
        aide = ctk.CTkFrame(corps, corner_radius=8, fg_color=CARTE)
        aide.grid(row=0, column=1, rowspan=2, sticky="nsew")

        ctk.CTkLabel(aide, text="Mode d'emploi", font=police(16, True)).pack(anchor="w", padx=18, pady=(14, 8))
        for titre, texte in AIDE:
            ctk.CTkLabel(aide, text=titre, font=police(13, True)).pack(anchor="w", padx=18)
            ctk.CTkLabel(aide, text=texte, font=police(12), text_color=TEXTE_SECONDAIRE,
                         wraplength=360, justify="left").pack(anchor="w", padx=18, pady=(0, 10))

        ctk.CTkLabel(aide, text="Bon à savoir", font=police(13, True)).pack(anchor="w", padx=18, pady=(6, 0))
        ctk.CTkLabel(aide, text=BON_A_SAVOIR, font=police(12), text_color=TEXTE_SECONDAIRE,
                     wraplength=360, justify="left").pack(anchor="w", padx=18, pady=(0, 14))

    def choisir_dossier(self):
        d = filedialog.askdirectory(initialdir=backend.dossier_des_exports(),
                                    title="Choisir le dossier d'un export (il contient Resume.md)")
        if d:
            self.charger_dossier(d)

    def ouvrir_dossier_exports(self):
        d = backend.dossier_des_exports()
        if not os.path.isdir(d):
            messagebox.showinfo("Dossier des exports",
                                f"Le dossier n'existe pas encore : il sera créé au premier export.\n\n{d}")
            return
        os.startfile(d)

    def charger_dossier(self, d):
        resume_data, fichiers = backend.parser_dossier_export(d)
        if not resume_data.get("valide"):
            messagebox.showwarning(
                "Export introuvable",
                f"Ce dossier ne contient pas d'export (fichier Resume.md absent) :\n{d}\n\n"
                "Choisissez le dossier qui porte le nom du rapport, dans PowerBI_Metadata."
            )
            return
        self.dossier_export_actif = resume_data["dossier_reel"]
        self.resume_data, self.fichiers_presents = resume_data, fichiers
        self.construire_ecran_resultats()

    def demarrer_extraction(self):
        self.btn_lancer.configure(state="disabled")
        self.progressbar.pack(fill="x", padx=18, pady=(0, 14))
        self.progressbar.start()
        self.lbl_statut.configure(text="Export en cours… (1 à 5 minutes)")
        threading.Thread(target=self._thread_export, daemon=True).start()

    def _thread_export(self):
        # Thread de travail : aucun appel Tk ici, tout passe par self.after().
        succes, dossier, log = backend.lancer_powershell_export()
        if succes and dossier:
            self.after(0, lambda: self.charger_dossier(dossier))
        else:
            self.after(0, lambda: self._afficher_erreur(log))

    def _afficher_erreur(self, log):
        self.progressbar.stop()
        self.progressbar.pack_forget()
        self.btn_lancer.configure(state="normal")
        self.lbl_statut.configure(text="L'export n'a pas abouti.")
        messagebox.showerror("Export interrompu",
                             f"Vérifiez qu'un rapport est ouvert dans Power BI Desktop, puis réessayez.\n\n{log}")

    # =========================================================================
    # ÉCRAN 2 : EXPORT
    # =========================================================================
    def construire_ecran_resultats(self):
        self.vider()
        d = self.resume_data

        # En-tête
        header = ctk.CTkFrame(self.main_container, fg_color="transparent")
        header.pack(fill="x", pady=(0, 12))

        gauche = ctk.CTkFrame(header, fg_color="transparent")
        gauche.pack(side="left", fill="x", expand=True)
        ctk.CTkLabel(gauche, text=d["nom_rapport"], font=police(22, True)).pack(anchor="w")
        ctk.CTkLabel(gauche, text=f"Export du {d['gen_info'].split(' en ')[0]}  ·  {self.dossier_export_actif}",
                     font=police(12), text_color=TEXTE_SECONDAIRE).pack(anchor="w")

        droite = ctk.CTkFrame(header, fg_color="transparent")
        droite.pack(side="right")
        bouton_secondaire(droite, "Ouvrir le dossier", lambda: os.startfile(self.dossier_export_actif)).pack(side="left", padx=4)
        bouton_secondaire(droite, "Accueil", self.construire_ecran_accueil).pack(side="left", padx=4)

        # Chiffres clés
        kpi = ctk.CTkFrame(self.main_container, fg_color="transparent")
        kpi.pack(fill="x")
        kpi.grid_columnconfigure((0, 1, 2), weight=1, uniform="kpi")

        cartes = [
            ("Modèle",
             f"{d['tables']} tables · {d['colonnes']} colonnes · {d['mesures']} mesures",
             f"{d['relations']} relations · {d['rls']} rôle(s) RLS · {d['produit']}"),
            ("Rapport",
             f"{d['pages']} pages · {d['visuels']} visuels",
             f"{d['champs_utilises']} champs utilisés dans les visuels, titres et filtres"),
            ("Pistes de nettoyage",
             f"{d['supprimables']} supprimables · {d['chaine_morte']} chaînes mortes",
             f"{d['intermediaire']} intermédiaires à conserver · source : {d['fiabilite']}"),
        ]
        for i, (titre, valeur, detail) in enumerate(cartes):
            c = ctk.CTkFrame(kpi, corner_radius=8, fg_color=CARTE)
            c.grid(row=0, column=i, sticky="nsew", padx=(0 if i == 0 else 6, 0 if i == 2 else 6))
            ctk.CTkLabel(c, text=titre, font=police(12), text_color=TEXTE_SECONDAIRE).pack(anchor="w", padx=14, pady=(10, 0))
            ctk.CTkLabel(c, text=valeur, font=police(15, True)).pack(anchor="w", padx=14)
            ctk.CTkLabel(c, text=detail, font=police(12), text_color=TEXTE_SECONDAIRE,
                         wraplength=300, justify="left").pack(anchor="w", padx=14, pady=(0, 10))

        # Onglets
        self.tabview = ctk.CTkTabview(self.main_container, segmented_button_selected_color=ACCENT,
                                      segmented_button_selected_hover_color=ACCENT_SURVOL)
        self.tabview.pack(fill="both", expand=True, pady=(12, 0))

        self.tab_prompts = self.tabview.add(f"Prompts ({len(CATALOGUE_PROMPTS)})")
        self.tab_fichiers = self.tabview.add(f"Fichiers ({len(self.fichiers_presents)})")
        self.tab_resume = self.tabview.add("Résumé")

        self.remplir_onglet_prompts()
        self.remplir_onglet_fichiers()
        self.remplir_onglet_resume()

    def remplir_onglet_prompts(self):
        ctk.CTkLabel(
            self.tab_prompts,
            text="Pour chaque prompt : « Copier le prompt » puis Ctrl+V dans une nouvelle conversation ; "
                 "« Copier les fichiers » puis Ctrl+V dans la même conversation ; envoyez.",
            font=police(12), text_color=TEXTE_SECONDAIRE, wraplength=1000, justify="left"
        ).pack(anchor="w", padx=6, pady=(0, 8))

        top_bar = ctk.CTkFrame(self.tab_prompts, fg_color="transparent")
        top_bar.pack(fill="x", pady=(0, 8))
        ctk.CTkSegmentedButton(top_bar, values=CATEGORIES, variable=self.filtre_categorie, font=police(12),
                               selected_color=ACCENT, selected_hover_color=ACCENT_SURVOL,
                               command=self.actualiser_liste_prompts).pack(side="left", padx=6)

        self.scroll_prompts = ctk.CTkScrollableFrame(self.tab_prompts, fg_color="transparent")
        self.scroll_prompts.pack(fill="both", expand=True)
        self.actualiser_liste_prompts(self.filtre_categorie.get())

    def fichiers_du_prompt(self, p):
        """(fichiers présents à joindre, fichiers requis absents)."""
        presents, absents = [], []
        facultatifs = p.get("facultatifs", [])
        for f_req in p["fichiers"]:
            existe, vrai_nom = backend.resoudre_fichier_attendu(f_req, self.fichiers_presents)
            if existe:
                presents.append(vrai_nom)
            elif f_req not in facultatifs:
                absents.append(f_req)
        return presents, absents

    def actualiser_liste_prompts(self, categorie_choisie):
        for w in self.scroll_prompts.winfo_children():
            w.destroy()

        for p in CATALOGUE_PROMPTS:
            if categorie_choisie != "Tous" and p["categorie"] != categorie_choisie:
                continue
            presents, absents = self.fichiers_du_prompt(p)

            card = ctk.CTkFrame(self.scroll_prompts, corner_radius=8, fg_color=CARTE_ONGLET)
            card.pack(fill="x", pady=4, padx=4)
            card.grid_columnconfigure(0, weight=1)

            texte = ctk.CTkFrame(card, fg_color="transparent")
            texte.grid(row=0, column=0, sticky="nsew", padx=14, pady=10)

            titre = ctk.CTkFrame(texte, fg_color="transparent")
            titre.pack(anchor="w")
            ctk.CTkLabel(titre, text=f"{p['id']}.  {p['titre']}", font=police(14, True)).pack(side="left")
            ctk.CTkLabel(titre, text=f"   {p['categorie']}", font=police(12), text_color=TEXTE_SECONDAIRE).pack(side="left")

            ctk.CTkLabel(texte, text=f"À joindre : {', '.join(presents) if presents else 'aucun fichier trouvé'}",
                         font=police(12), text_color=TEXTE_SECONDAIRE, wraplength=640,
                         justify="left").pack(anchor="w", pady=(2, 0))
            if absents:
                ctk.CTkLabel(texte, text=f"Absent de cet export : {', '.join(absents)}",
                             font=police(12), text_color=ALERTE, wraplength=640, justify="left").pack(anchor="w")

            retour = ctk.CTkLabel(texte, text="", font=police(12), text_color=OK,
                                  wraplength=640, justify="left")  # affiché après un clic

            actions = ctk.CTkFrame(card, fg_color="transparent")
            actions.grid(row=0, column=1, sticky="e", padx=14, pady=10)
            bouton_principal(actions, "Copier le prompt", lambda pr=p, r=retour: self.copier_prompt(pr, r),
                             largeur=150).pack(side="left", padx=(0, 6))
            btn_fichiers = bouton_secondaire(
                actions, f"Copier les fichiers ({len(presents)})",
                lambda f=presents, r=retour: self.copier_fichiers(f, r), largeur=170)
            btn_fichiers.pack(side="left")
            if not presents:
                btn_fichiers.configure(state="disabled")

    @staticmethod
    def signaler(retour, texte, couleur):
        retour.configure(text=texte, text_color=couleur)
        if texte and not retour.winfo_ismapped():
            retour.pack(anchor="w", pady=(2, 0))
        elif not texte:
            retour.pack_forget()

    def copier_prompt(self, prompt_data, retour):
        self.signaler(retour, "Préparation du prompt…", TEXTE_SECONDAIRE)
        self.update_idletasks()
        ok, texte = backend.construire_prompt(prompt_data["id"], self.dossier_export_actif)
        if not ok:
            self.signaler(retour, "", OK)
            messagebox.showerror("Prompt non copié", f"Le prompt {prompt_data['id']} n'a pas pu être construit :\n\n{texte}")
            return
        self.clipboard_clear()
        self.clipboard_append(texte)
        self.update()
        self.signaler(retour, "Prompt copié. Collez-le (Ctrl+V) dans une nouvelle conversation, "
                              "puis copiez les fichiers.", OK)

    def copier_fichiers(self, noms, retour):
        chemins = [os.path.join(self.dossier_export_actif, n) for n in noms]
        ok, message = backend.copier_fichiers_presse_papiers(chemins)
        if ok:
            self.signaler(retour, f"{message} Collez-les (Ctrl+V) dans la même conversation. "
                                  "Si l'assistant refuse le collage, glissez-les depuis le dossier.", OK)
        else:
            self.signaler(retour, message, ALERTE)

    def remplir_onglet_fichiers(self):
        scroll = ctk.CTkScrollableFrame(self.tab_fichiers, fg_color="transparent")
        scroll.pack(fill="both", expand=True)
        scroll.grid_columnconfigure((0, 1), weight=1, uniform="f")

        for index, (nom_f, taille_f) in enumerate(self.fichiers_presents):
            col, row = index % 2, index // 2
            f_card = ctk.CTkFrame(scroll, corner_radius=6, fg_color=CARTE_ONGLET)
            f_card.grid(row=row, column=col, sticky="ew", padx=4, pady=3)

            ctk.CTkLabel(f_card, text=nom_f, font=police(12, True)).pack(side="left", padx=(12, 6), pady=6)
            ctk.CTkLabel(f_card, text=taille_f, font=police(12), text_color=TEXTE_SECONDAIRE).pack(side="left")

            chemin = os.path.join(self.dossier_export_actif, nom_f)
            bouton_secondaire(f_card, "Ouvrir", lambda p=chemin: os.startfile(p), largeur=70).pack(side="right", padx=8)

    def remplir_onglet_resume(self):
        tb = ctk.CTkTextbox(self.tab_resume, font=ctk.CTkFont(family="Consolas", size=13))
        tb.pack(fill="both", expand=True, padx=5, pady=5)
        tb.insert("0.0", self.resume_data.get("texte_brut", ""))
        tb.configure(state="disabled")


if __name__ == "__main__":
    # Lancée par pythonw (sans console) : une erreur au démarrage serait
    # invisible. On l'affiche et on indique le mode console de secours.
    try:
        app = ApexApp()
        app.mainloop()
    except Exception as erreur:
        import traceback
        import tkinter as tk
        detail = traceback.format_exc()
        racine = tk.Tk()
        racine.withdraw()
        messagebox.showerror(
            "APEX — erreur au démarrage",
            f"L'interface n'a pas pu démarrer : {erreur}\n\n"
            "L'export reste disponible en mode console :\n"
            "src\\Export-PowerBIMetadata-Full.ps1\n\n" + detail[-1500:]
        )
        racine.destroy()
