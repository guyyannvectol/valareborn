const dialog = document.querySelector("#search-dialog");
const trigger = document.querySelector(".search-trigger");
const input = document.querySelector("#search-input");
const status = document.querySelector("#search-status");
const results = document.querySelector("#search-results");
const normalize = value => value.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "");
let index;
let indexRequest;

function showResults() {
  if (!index) return;
  const words = normalize(input.value.trim()).split(/\s+/).filter(Boolean);
  const matches = words.length ? index.map(page => {
    const score = words.reduce((total, word) => {
      if (total < 0) return total;
      if (page.normalTitle.includes(word)) return total + 5;
      if (page.normalDescription.includes(word)) return total + 3;
      return page.normalText.includes(word) ? total + 1 : -1;
    }, 0);
    return { page, score };
  }).filter(match => match.score >= 0).sort((a, b) => b.score - a.score) : [];

  status.textContent = !words.length ? "Saisissez un mot pour rechercher dans les guides et l’API."
    : !matches.length ? "Aucun chapitre correspondant."
      : `${matches.length} chapitre${matches.length === 1 ? "" : "s"} trouvé${matches.length === 1 ? "" : "s"}.`;
  results.replaceChildren(...matches.map(({ page }) => {
    const item = document.createElement("li");
    const link = document.createElement("a");
    const title = document.createElement("strong");
    const description = document.createElement("span");
    link.href = page.url;
    title.textContent = page.title;
    description.textContent = page.description;
    link.append(title, description);
    item.append(link);
    return item;
  }));
}

async function openSearch() {
  if (dialog.open) return;
  dialog.showModal();
  input.focus();
  input.select();
  if (index) return;

  status.textContent = "Chargement…";
  try {
    indexRequest ??= fetch("/assets/search.json").then(response => {
      if (!response.ok) throw new Error("Index indisponible");
      return response.json();
    });
    index = (await indexRequest).map(page => ({
      ...page,
      normalTitle: normalize(page.title),
      normalDescription: normalize(page.description),
      normalText: normalize(page.text),
    }));
    showResults();
  } catch {
    indexRequest = undefined;
    status.textContent = "Recherche indisponible. Fermez la fenêtre pour réessayer.";
  }
}

if (typeof dialog.showModal === "function") {
  trigger.hidden = false;
  trigger.addEventListener("click", openSearch);
  input.addEventListener("input", showResults);
  dialog.querySelector(".search-close").addEventListener("click", () => dialog.close());
  dialog.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      event.preventDefault();
      dialog.close();
    }
  });
  document.addEventListener("keydown", event => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
      event.preventDefault();
      openSearch();
    }
  });
}

if (navigator.clipboard) {
  for (const button of document.querySelectorAll(".copy")) {
    button.hidden = false;
    const label = button.querySelector("span");
    let reset;
    button.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(button.closest(".code-box").querySelector("code").textContent);
        label.textContent = "Copié";
      } catch {
        label.textContent = "Échec";
      }
      button.setAttribute("aria-label", label.textContent);
      clearTimeout(reset);
      reset = setTimeout(() => {
        label.textContent = "Copier";
        button.setAttribute("aria-label", "Copier le code");
      }, 1600);
    });
  }
}
