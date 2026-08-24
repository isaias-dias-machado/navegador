const shareButton = document.querySelector("[data-share]");
const toast = document.querySelector(".toast");
const newsletterForm = document.querySelector(".newsletter__form");
const donationDialog = document.querySelector("[data-donation-dialog]");
const donationForm = document.querySelector("[data-donation-form]");
const donationError = document.querySelector("[data-donation-error]");
const donationSubmit = donationForm?.querySelector("[type='submit']");
const currencyFormatter = new Intl.NumberFormat("pt-PT", {
  style: "currency",
  currency: "EUR",
});

let pollToken = 0;
let pollDeadline = 0;

const showDonationStep = (step) => {
  document.querySelectorAll("[data-donation-step]").forEach((element) => {
    element.hidden = element.dataset.donationStep !== step;
  });
};

const openDonationDialog = (amount = "") => {
  pollToken += 1;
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
  pollToken += 1;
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

donationDialog?.addEventListener("cancel", () => {
  pollToken += 1;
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
  const successful = kind === "paid";
  const icon = document.querySelector("[data-donation-result-icon]");

  icon.textContent = successful ? "✓" : kind === "pending" ? "…" : "!";
  icon.dataset.kind = kind;
  document.querySelector("[data-donation-result-label]").textContent = successful
    ? "Pagamento confirmado"
    : "Pedido não concluído";
  document.querySelector("[data-donation-result-title]").textContent = title;
  document.querySelector("[data-donation-result-message]").textContent = message;
  showDonationStep("result");
};

const pollDonation = async (orderId, token) => {
  if (token !== pollToken) return;

  if (Date.now() >= pollDeadline) {
    showDonationResult(
      "pending",
      "Ainda sem confirmação",
      "Não recebemos a confirmação a tempo. Se aprovaste o pedido, o pagamento será registado quando a confirmação chegar.",
    );
    return;
  }

  try {
    const response = await fetch(`/api/donations/${encodeURIComponent(orderId)}`, {
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    const donation = await response.json();

    if (!response.ok) throw new Error("status request failed");
    if (token !== pollToken) return;

    if (donation.status === "paid") {
      showDonationResult(
        "paid",
        "Obrigado pelo teu apoio!",
        "O pagamento foi confirmado e o teu donativo ficou registado.",
      );
      return;
    }

    if (donation.status === "rejected") {
      showDonationResult(
        "rejected",
        "Pedido recusado",
        "O pedido foi recusado no MB WAY. Podes fechar esta janela e tentar novamente.",
      );
      return;
    }

    if (donation.status === "expired") {
      showDonationResult(
        "expired",
        "O pedido expirou",
        "O tempo para aprovar terminou. Fecha esta janela e cria um novo pedido.",
      );
      return;
    }

    if (donation.status === "failed") {
      showDonationResult(
        "failed",
        "Não foi possível criar o pedido",
        "Tenta novamente dentro de alguns instantes.",
      );
      return;
    }
  } catch {
    // A temporary network error should not stop a payment that may still be approved.
  }

  window.setTimeout(() => pollDonation(orderId, token), 3000);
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
  const email = formData.get("email").trim();
  if (email) payload.email = email;

  donationSubmit.disabled = true;
  donationSubmit.textContent = "A enviar…";

  try {
    const response = await fetch("/api/donations", {
      method: "POST",
      headers: {
        Accept: "application/json",
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });
    const donation = await response.json().catch(() => ({}));

    if (!response.ok) {
      throw new Error(donation.error || "payment request failed");
    }

    document.querySelector("[data-donation-amount]").textContent = currencyFormatter.format(
      Number(donation.amount),
    );
    document.querySelector("[data-donation-order]").textContent = donation.orderId;
    showDonationStep("waiting");

    pollDeadline = Date.now() + 5 * 60 * 1000;
    pollToken += 1;
    pollDonation(donation.orderId, pollToken);
  } catch {
    donationError.textContent =
      "Não foi possível enviar o pedido MB WAY. Confirma os dados ou tenta novamente dentro de instantes.";
    donationError.hidden = false;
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
