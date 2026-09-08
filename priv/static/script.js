const shareButton = document.querySelector("[data-share]");
const toast = document.querySelector(".toast");
const newsletterForm = document.querySelector(".newsletter__form");
const donationDialog = document.querySelector("[data-donation-dialog]");
const donationForm = document.querySelector("[data-donation-form]");
const donationError = document.querySelector("[data-donation-error]");
const donationSubmit = donationForm?.querySelector("[type='submit']");
const campaignElements = {
  donated: document.querySelector("[data-campaign-donated]"),
  target: document.querySelector("[data-campaign-target]"),
  percentage: document.querySelector("[data-campaign-percentage]"),
  supporters: document.querySelector("[data-campaign-supporters]"),
  days: document.querySelector("[data-campaign-days]"),
  progress: document.querySelector("[data-campaign-progress]"),
};
const euroFormatter = new Intl.NumberFormat("pt-PT", {
  style: "currency",
  currency: "EUR",
  minimumFractionDigits: 0,
  maximumFractionDigits: 2,
});
const integerFormatter = new Intl.NumberFormat("pt-PT");

const validCampaignOverview = (overview) =>
  Number.isSafeInteger(overview?.donatedCents) &&
  overview.donatedCents >= 0 &&
  Number.isSafeInteger(overview.targetCents) &&
  overview.targetCents > 0 &&
  Number.isSafeInteger(overview.fundedPercentage) &&
  overview.fundedPercentage >= 0 &&
  Number.isSafeInteger(overview.supporters) &&
  overview.supporters >= 0 &&
  Number.isSafeInteger(overview.daysRemaining) &&
  overview.daysRemaining >= 0;

const loadCampaignOverview = async () => {
  try {
    const response = await fetch("/api/campaign", {
      headers: { Accept: "application/json" },
      cache: "no-store",
    });

    if (!response.ok) return;

    const overview = await response.json();

    if (!validCampaignOverview(overview)) return;

    const progressPercentage = Math.min(overview.fundedPercentage, 100);

    campaignElements.donated.textContent = euroFormatter.format(overview.donatedCents / 100);
    campaignElements.target.textContent = euroFormatter.format(overview.targetCents / 100);
    campaignElements.percentage.textContent = `${integerFormatter.format(overview.fundedPercentage)}%`;
    campaignElements.supporters.textContent = integerFormatter.format(overview.supporters);
    campaignElements.days.textContent = integerFormatter.format(overview.daysRemaining);
    campaignElements.progress.setAttribute("aria-valuenow", progressPercentage);
    campaignElements.progress.setAttribute(
      "aria-label",
      `Campaign is ${overview.fundedPercentage} percent funded`,
    );
    campaignElements.progress.querySelector(".progress__value").style.width = `${progressPercentage}%`;
  } catch {
    // Keep the sample values rendered in index.html when the backend is unavailable.
  }
};

loadCampaignOverview();

const showDonationStep = (step) => {
  document.querySelectorAll("[data-donation-step]").forEach((element) => {
    element.hidden = element.dataset.donationStep !== step;
  });
};

const openDonationDialog = (amount = "") => {
  donationForm?.reset();
  donationError.hidden = true;
  donationError.textContent = "";
  showDonationStep("form");

  if (amount && donationForm) donationForm.elements.amount.value = amount;

  if (typeof donationDialog.showModal === "function") {
    donationDialog.showModal();
  } else {
    donationDialog.setAttribute("open", "");
  }

  window.setTimeout(() => donationForm?.elements.amount.focus(), 50);
};

const closeDonationDialog = () => {
  if (typeof donationDialog.close === "function") {
    donationDialog.close();
  } else {
    donationDialog.removeAttribute("open");
  }
};

document.querySelectorAll("[data-donate]").forEach((button) => {
  button.addEventListener("click", (event) => {
    event.preventDefault();
    openDonationDialog(button.dataset.donateAmount);
  });
});

document.querySelectorAll("[data-donation-close], [data-donation-finish]").forEach((button) => {
  button.addEventListener("click", closeDonationDialog);
});

donationDialog?.addEventListener("click", (event) => {
  if (event.target === donationDialog) closeDonationDialog();
});

const normaliseMobileNumber = (value) => {
  const digits = value.replace(/\D/g, "");

  if (digits.length === 9) return `351#${digits}`;
  if (digits.length === 12 && digits.startsWith("351")) return `351#${digits.slice(3)}`;

  return null;
};

const showDonationResult = (kind, title, message) => {
  const successful = kind === "pending";
  const icon = document.querySelector("[data-donation-result-icon]");

  icon.textContent = successful ? "✓" : "!";
  icon.dataset.kind = kind;
  document.querySelector("[data-donation-result-label]").textContent = successful
    ? "Pedido enviado"
    : "Pedido não concluído";
  document.querySelector("[data-donation-result-title]").textContent = title;
  document.querySelector("[data-donation-result-message]").textContent = message;
  showDonationStep("result");
};

const showAmbiguousDonation = () => {
  showDonationResult(
    "pending",
    "Confirma no MB WAY",
    "Verifica a aplicação MB WAY. Se o pedido não aparecer, podes tentar novamente. Cada pedido só é cobrado se o confirmares.",
  );
};

const responseWithinFourSeconds = async (request) => {
  const response = request
    .then(async (result) => ({ result, body: await result.json().catch(() => ({})) }))
    .catch(() => ({ ambiguous: true }));
  const deadline = new Promise((resolve) => {
    window.setTimeout(() => resolve({ ambiguous: true }), 4000);
  });

  return Promise.race([response, deadline]);
};

donationForm?.addEventListener("submit", async (event) => {
  event.preventDefault();
  donationError.hidden = true;

  if (!donationForm.reportValidity()) return;

  const formData = new FormData(donationForm);
  const mobileNumber = normaliseMobileNumber(formData.get("mobileNumber"));

  if (!mobileNumber) {
    donationError.textContent = "Introduz um número de telemóvel português com 9 dígitos.";
    donationError.hidden = false;
    donationForm.elements.mobileNumber.focus();
    return;
  }

  const amount = Number.parseFloat(formData.get("amount"));
  const payload = {
    amount: amount.toFixed(2),
    mobileNumber,
  };

  donationSubmit.disabled = true;
  donationSubmit.textContent = "A enviar…";

  try {
    const request = fetch("/api/donations", {
      method: "POST",
      headers: {
        Accept: "application/json",
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });
    const response = await responseWithinFourSeconds(request);

    if (response.ambiguous || response.result.ok) {
      showAmbiguousDonation();
    } else if (response.body.error === "declined") {
      showDonationResult(
        "declined",
        "Pedido recusado",
        "Confirma o número e os dados no MB WAY antes de tentares novamente.",
      );
    } else if (response.body.error === "unsuccessful") {
      showDonationResult(
        "failed",
        "Não foi possível criar o pedido",
        "Tenta novamente dentro de alguns instantes.",
      );
    } else if (response.body.error === "rate_limit_hit") {
      donationError.textContent = "Foram feitos demasiados pedidos. Tenta novamente mais tarde.";
      donationError.hidden = false;
    } else if (response.body.error === "bad_phone_number") {
      donationError.textContent = "Introduz um número de telemóvel português com 9 dígitos.";
      donationError.hidden = false;
    } else if (response.body.error === "bad_amount") {
      donationError.textContent = "Introduz um valor de donativo válido.";
      donationError.hidden = false;
    } else {
      donationError.textContent = "Não foi possível enviar o pedido. Tenta novamente.";
      donationError.hidden = false;
    }
  } catch {
    showAmbiguousDonation();
  } finally {
    donationSubmit.disabled = false;
    donationSubmit.textContent = "Enviar pedido MB WAY";
  }
});

shareButton?.addEventListener("click", async () => {
  const shareData = {
    title: document.title,
    text: "Ajuda-nos a criar O Navegador 20.",
    url: window.location.href,
  };

  if (navigator.share) {
    try {
      await navigator.share(shareData);
      return;
    } catch (error) {
      if (error.name === "AbortError") return;
    }
  }

  try {
    await navigator.clipboard.writeText(window.location.href);
    toast.hidden = false;
    window.setTimeout(() => {
      toast.hidden = true;
    }, 2400);
  } catch {
    window.prompt("Copia a ligação do projeto:", window.location.href);
  }
});

newsletterForm?.addEventListener("submit", (event) => {
  event.preventDefault();
  const input = newsletterForm.querySelector(".newsletter__input");
  if (!input.reportValidity()) return;
  const button = newsletterForm.querySelector(".newsletter__submit");
  button.textContent = "✓";
  input.value = "";
  input.placeholder = "Thanks for joining";
});
