# src/ui_app.py
"""Interface graphique CustomTkinter pour Agent PBI."""

import os
import threading
import customtkinter as ctk
from tkinter import filedialog, messagebox

from ui_catalogue import CATALOGUE_PROMPTS
import ui_backend as backend

ctk.set_appearance_mode("Dark")
ctk.set_default_color_theme("blue")


class AgentPBIApp(ctk.CTk):
    def __init__(self):
        super().__init__()

        self.title("Agent PBI — Diagnostic, Documentation & Assistant IA")
        self.geometry("1080x760")
        self.minsize(940, 660)

        self.dossier_export_actif = ctk.StringVar(value=backend.detecter_dernier_export())
        self.filtre_categorie = ctk.StringVar(value="Tous")

        self.resume_data = {}
        self.fichiers_presents = []

        self.main_container = ctk.CTkFrame(self, fg_color="transparent")
        self.main_container.pack(fill="both", expand=True, padx=20, pady=15)

        self.construire_ecran_accueil()

    # =========================================================================
    # ÉCRAN 1 : ACCUEIL
    # =========================================================================
    def construire_ecran_accueil(self):
        for w in self.main_container.winfo_children():
            w.destroy()

        card = ctk.CTkFrame(self.main_container, corner_radius=12)
        card.place(relx=0.5, rely=0.5, anchor="center", relwidth=0.80, relheight=0.70)

        ctk.CTkLabel(card, text="⚡ Agent PBI — Extracteur & Assistant IA", font=ctk.CTkFont(size=24, weight="bold")).pack(pady=(35, 5))
        ctk.CTkLabel(
            card,
            text="Extrayez en un clic les métadonnées de votre rapport Power BI Desktop ouvert\nou explorez un dossier d'export déjà généré.",
            font=ctk.CTkFont(size=13), text_color="gray70", justify="center"
        ).pack(pady=(0, 25))

        frame_dir = ctk.CTkFrame(card, fg_color="transparent")
        frame_dir.pack(fill="x", padx=45, pady=5)

        ctk.CTkLabel(frame_dir, text="Dossier d'export détecté (PowerBI_Metadata) :", font=ctk.CTkFont(weight="bold")).pack(anchor="w", pady=(0, 5))

        sub_dir = ctk.CTkFrame(frame_dir, fg_color="transparent")
        sub_dir.pack(fill="x")

        ctk.CTkEntry(sub_dir, textvariable=self.dossier_export_actif, height=36).pack(side="left", fill="x", expand=True, padx=(0, 10))
        ctk.CTkButton(sub_dir, text="📁 Parcourir...", width=120, height=36, fg_color="#3B4252", hover_color="#4C566A", command=self.choisir_dossier).pack(side="right")

        self.lbl_statut = ctk.CTkLabel(card, text="Prêt.", font=ctk.CTkFont(size=12, slant="italic"), text_color="gray60")
        self.lbl_statut.pack(pady=(25, 5))

        self.progressbar = ctk.CTkProgressBar(card, width=480, height=12, mode="indeterminate")
        self.progressbar.pack(pady=(0, 25))

        btn_row = ctk.CTkFrame(card, fg_color="transparent")
        btn_row.pack()

        self.btn_lancer = ctk.CTkButton(
            btn_row, text="🚀 Lancer l'export Power BI ouvert",
            font=ctk.CTkFont(size=14, weight="bold"), height=44, width=265,
            fg_color="#2FA572", hover_color="#248259", command=self.demarrer_extraction
        )
        self.btn_lancer.pack(side="left", padx=8)

        self.btn_ouvrir = ctk.CTkButton(
            btn_row, text="📂 Ouvrir le dossier sélectionné",
            font=ctk.CTkFont(size=14, weight="bold"), height=44, width=245,
            fg_color="#0078D4", hover_color="#106EBE", command=self.charger_dossier_selectionne
        )
        self.btn_ouvrir.pack(side="left", padx=8)

    def choisir_dossier(self):
        d = filedialog.askdirectory(initialdir=self.dossier_export_actif.get(), title="Choisir le dossier d'export du rapport")
        if d:
            self.dossier_export_actif.set(d)

    def charger_dossier_selectionne(self):
        d = self.dossier_export_actif.get()
        self.resume_data, self.fichiers_presents = backend.parser_dossier_export(d)
        if not self.resume_data.get("valide"):
            messagebox.showwarning(
                "Dossier invalide",
                f"Aucun fichier 'Resume.md' n'a été trouvé dans :\n{d}\n\n"
                "Cliquez sur 'Parcourir...' et sélectionnez le dossier de votre rapport (ex: PowerBI_Metadata\\Suivi métriques Alertes_V2)."
            )
            return
        self.dossier_export_actif.set(self.resume_data["dossier_reel"])
        self.construire_ecran_resultats()

    def demarrer_extraction(self):
        self.btn_lancer.configure(state="disabled")
        self.btn_ouvrir.configure(state="disabled")
        self.progressbar.start()
        self.lbl_statut.configure(text="Extraction Power BI Desktop en cours (TOM + DMV + Visuels)...")
        threading.Thread(target=self._thread_export, daemon=True).start()

    def _thread_export(self):
        # Thread de travail : aucun appel Tk ici, tout passe par self.after().
        succes, dossier, log = backend.lancer_powershell_export()
        if succes and dossier:
            resume_data, fichiers = backend.parser_dossier_export(dossier)
            self.after(0, lambda: self._afficher_export(dossier, resume_data, fichiers))
        else:
            self.after(0, lambda: self._afficher_erreur(log))

    def _afficher_export(self, dossier, resume_data, fichiers):
        self.dossier_export_actif.set(dossier)
        self.resume_data, self.fichiers_presents = resume_data, fichiers
        self.construire_ecran_resultats()

    def _afficher_erreur(self, log):
        self.progressbar.stop()
        self.btn_lancer.configure(state="normal")
        self.btn_ouvrir.configure(state="normal")
        self.lbl_statut.configure(text="Échec de l'export.")
        messagebox.showerror("Erreur lors de l'export", f"Vérifiez qu'un rapport Power BI Desktop est bien ouvert.\n\n{log}")

    # =========================================================================
    # ÉCRAN 2 : RÉSULTATS & PROMPTS
    # =========================================================================
    def construire_ecran_resultats(self):
        self.progressbar.stop()
        for w in self.main_container.winfo_children():
            w.destroy()

        d = self.resume_data

        # En-tête
        header = ctk.CTkFrame(self.main_container, fg_color="transparent")
        header.pack(fill="x", pady=(0, 10))

        gauche = ctk.CTkFrame(header, fg_color="transparent")
        gauche.pack(side="left")
        ctk.CTkLabel(gauche, text=f"✅ {d['nom_rapport']}", font=ctk.CTkFont(size=22, weight="bold"), text_color="#2FA572").pack(anchor="w")
        ctk.CTkLabel(gauche, text=f"Généré le {d['gen_info']}  |  📁 {self.dossier_export_actif.get()}", font=ctk.CTkFont(size=12), text_color="gray60").pack(anchor="w")

        droite = ctk.CTkFrame(header, fg_color="transparent")
        droite.pack(side="right")
        ctk.CTkButton(droite, text="📂 Ouvrir dans Windows", width=170, fg_color="#3B4252", hover_color="#4C566A", command=lambda: os.startfile(self.dossier_export_actif.get())).pack(side="left", padx=5)
        ctk.CTkButton(droite, text="🔄 Autre export", width=130, fg_color="transparent", border_width=1, command=self.construire_ecran_accueil).pack(side="left", padx=5)

        # Cartes KPI
        kpi = ctk.CTkFrame(self.main_container, fg_color="transparent")
        kpi.pack(fill="x", pady=5)
        kpi.grid_columnconfigure((0, 1, 2), weight=1)

        c1 = ctk.CTkFrame(kpi, corner_radius=8)
        c1.grid(row=0, column=0, sticky="nsew", padx=(0, 8), ipadx=10, ipady=8)
        ctk.CTkLabel(c1, text="🧊 Architecture Modèle", font=ctk.CTkFont(size=14, weight="bold")).pack(anchor="w", padx=12, pady=(8, 4))
        ctk.CTkLabel(c1, text=f"{d['tables']} Tables  •  {d['colonnes']} Colonnes  •  {d['mesures']} Mesures", font=ctk.CTkFont(size=13, weight="bold"), text_color="#61AFEF").pack(anchor="w", padx=12)
        ctk.CTkLabel(c1, text=f"{d['relations']} Relations  |  {d['rls']} Rôle RLS  |  {d['produit']}", font=ctk.CTkFont(size=11), text_color="gray60").pack(anchor="w", padx=12, pady=(2, 6))

        c2 = ctk.CTkFrame(kpi, corner_radius=8)
        c2.grid(row=0, column=1, sticky="nsew", padx=4, ipadx=10, ipady=8)
        ctk.CTkLabel(c2, text="📊 Couche Rapport", font=ctk.CTkFont(size=14, weight="bold")).pack(anchor="w", padx=12, pady=(8, 4))
        ctk.CTkLabel(c2, text=f"{d['pages']} Pages  •  {d['visuels']} Visuels", font=ctk.CTkFont(size=13, weight="bold"), text_color="#C678DD").pack(anchor="w", padx=12)
        ctk.CTkLabel(c2, text=f"{d['champs_utilises']} champs utilisés dans les visuels, titres et filtres", font=ctk.CTkFont(size=11), text_color="gray60").pack(anchor="w", padx=12, pady=(2, 6))

        c3 = ctk.CTkFrame(kpi, corner_radius=8, border_width=1, border_color="#E5C07B")
        c3.grid(row=0, column=2, sticky="nsew", padx=(8, 0), ipadx=10, ipady=8)
        ctk.CTkLabel(c3, text=f"🧹 Pistes de nettoyage ({d['fiabilite']})", font=ctk.CTkFont(size=14, weight="bold"), text_color="#E5C07B").pack(anchor="w", padx=12, pady=(8, 4))
        ctk.CTkLabel(c3, text=f"{d['supprimables']} Supprimables  •  {d['chaine_morte']} Chaînes mortes", font=ctk.CTkFont(size=13, weight="bold"), text_color="#E06C75").pack(anchor="w", padx=12)
        ctk.CTkLabel(c3, text=f"{d['intermediaire']} Intermédiaires à conserver (24_Champs_NonUtilises.csv)", font=ctk.CTkFont(size=11), text_color="gray60").pack(anchor="w", padx=12, pady=(2, 6))

        # Onglets
        self.tabview = ctk.CTkTabview(self.main_container, height=480)
        self.tabview.pack(fill="both", expand=True, pady=(10, 0))

        self.tab_prompts = self.tabview.add(f"🤖 1. Prompts IA ({len(CATALOGUE_PROMPTS)})")
        self.tab_fichiers = self.tabview.add(f"📁 2. Fichiers produits ({len(self.fichiers_presents)})")
        self.tab_resume = self.tabview.add("📝 3. Resume.md")

        self.remplir_onglet_prompts()
        self.remplir_onglet_fichiers()
        self.remplir_onglet_resume()

    def remplir_onglet_prompts(self):
        top_bar = ctk.CTkFrame(self.tab_prompts, fg_color="transparent")
        top_bar.pack(fill="x", pady=(0, 10))

        ctk.CTkLabel(top_bar, text="Catégorie :", font=ctk.CTkFont(size=13, weight="bold")).pack(side="left", padx=(5, 10))
        categories = ["Tous", "Optimisation", "Documentation", "Audit & Qualité", "Migration & Suivi"]
        ctk.CTkSegmentedButton(top_bar, values=categories, variable=self.filtre_categorie, command=self.actualiser_liste_prompts).pack(side="left")

        self.lbl_toast = ctk.CTkLabel(top_bar, text="", font=ctk.CTkFont(size=12, weight="bold"), text_color="#2FA572")
        self.lbl_toast.pack(side="right", padx=10)

        self.scroll_prompts = ctk.CTkScrollableFrame(self.tab_prompts, fg_color="transparent")
        self.scroll_prompts.pack(fill="both", expand=True)
        self.actualiser_liste_prompts("Tous")

    def actualiser_liste_prompts(self, categorie_choisie):
        for w in self.scroll_prompts.winfo_children():
            w.destroy()

        for p in CATALOGUE_PROMPTS:
            if categorie_choisie != "Tous" and p["categorie"] != categorie_choisie:
                continue

            presents, absents = [], []
            facultatifs = p.get("facultatifs", [])
            for f_req in p["fichiers"]:
                existe, vrai_nom = backend.resoudre_fichier_attendu(f_req, self.fichiers_presents)
                if existe:
                    presents.append(vrai_nom)
                elif f_req not in facultatifs:
                    absents.append(f_req)

            card = ctk.CTkFrame(self.scroll_prompts, corner_radius=8, fg_color=("gray90", "#21252B"))
            card.pack(fill="x", pady=6, padx=4)

            row_top = ctk.CTkFrame(card, fg_color="transparent")
            row_top.pack(fill="x", padx=12, pady=(10, 4))

            ctk.CTkLabel(row_top, text=f" #{p['id']} • {p['categorie']} ", font=ctk.CTkFont(size=11, weight="bold"), fg_color="#3B4252", corner_radius=4).pack(side="left", padx=(0, 10))
            ctk.CTkLabel(row_top, text=p["titre"], font=ctk.CTkFont(size=15, weight="bold")).pack(side="left")

            ctk.CTkButton(
                row_top, text="📋 Copier le Prompt", width=155, height=30,
                fg_color="#0078D4", hover_color="#106EBE",
                command=lambda pr=p: self.copier_prompt(pr)
            ).pack(side="right", padx=(6, 0))

            ctk.CTkLabel(
                card, text=f"📎 Fichiers à joindre : {', '.join(presents if presents else p['fichiers'])}",
                font=ctk.CTkFont(size=12), text_color="gray70", wraplength=860, justify="left"
            ).pack(anchor="w", padx=12, pady=(2, 4))

            if absents:
                ctk.CTkLabel(
                    card, text=f"⚠️ ATTENTION, absents de cet export : {', '.join(absents)}",
                    font=ctk.CTkFont(size=11, weight="bold"), text_color="#E5C07B", wraplength=860, justify="left"
                ).pack(anchor="w", padx=12, pady=(0, 8))
            else:
                ctk.CTkLabel(
                    card, text="✅ Tous les fichiers requis sont présents dans le dossier.",
                    font=ctk.CTkFont(size=11), text_color="#2FA572"
                ).pack(anchor="w", padx=12, pady=(0, 8))

    def copier_prompt(self, prompt_data):
        self.lbl_toast.configure(text=f"Préparation du prompt #{prompt_data['id']}...")
        self.update_idletasks()
        ok, texte = backend.construire_prompt(prompt_data["id"], self.dossier_export_actif.get())
        if not ok:
            self.lbl_toast.configure(text="")
            messagebox.showerror("Prompt non copié", f"Le prompt #{prompt_data['id']} n'a pas pu être construit :\n\n{texte}")
            return
        self.clipboard_clear()
        self.clipboard_append(texte)
        self.update()
        self.lbl_toast.configure(text=f"✅ Prompt #{prompt_data['id']} copié dans le presse-papiers !")

    def remplir_onglet_fichiers(self):
        scroll = ctk.CTkScrollableFrame(self.tab_fichiers, fg_color="transparent")
        scroll.pack(fill="both", expand=True)
        scroll.grid_columnconfigure((0, 1), weight=1)

        for index, (nom_f, taille_f) in enumerate(self.fichiers_presents):
            col, row = index % 2, index // 2
            f_card = ctk.CTkFrame(scroll, corner_radius=6, fg_color=("gray90", "#21252B"))
            f_card.grid(row=row, column=col, sticky="ew", padx=6, pady=4)

            icone = "📊" if nom_f.endswith(".csv") else ("🖼️" if nom_f.endswith(".svg") else "📄")
            ctk.CTkLabel(f_card, text=f"{icone}  {nom_f} ({taille_f})", font=ctk.CTkFont(size=12, weight="bold")).pack(side="left", padx=10, pady=8)

            chemin = os.path.join(self.dossier_export_actif.get(), nom_f)
            ctk.CTkButton(f_card, text="Ouvrir", width=65, height=24, fg_color="#3B4252", command=lambda p=chemin: os.startfile(p)).pack(side="right", padx=8)

    def remplir_onglet_resume(self):
        tb = ctk.CTkTextbox(self.tab_resume, font=ctk.CTkFont(family="Consolas", size=13))
        tb.pack(fill="both", expand=True, padx=5, pady=5)
        tb.insert("0.0", self.resume_data.get("texte_brut", ""))
        tb.configure(state="disabled")


if __name__ == "__main__":
    # Lancée par pythonw (sans console) : une erreur au démarrage serait
    # invisible. On l'affiche et on indique le mode console de secours.
    try:
        app = AgentPBIApp()
        app.mainloop()
    except Exception as erreur:
        import traceback
        import tkinter as tk
        detail = traceback.format_exc()
        racine = tk.Tk()
        racine.withdraw()
        messagebox.showerror(
            "Agent PBI — erreur au démarrage",
            f"L'interface n'a pas pu démarrer : {erreur}\n\n"
            "L'export reste disponible en mode console :\n"
            "src\\Export-PowerBIMetadata-Full.ps1\n\n" + detail[-1500:]
        )
        racine.destroy()