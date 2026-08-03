"use strict";

const examples = {
  accepted: [
    "coinService:addCoins(10)",
    "coinService:addCoins(25)",
    "coinService:addCoins(15)",
  ].join("\n"),
  types: [
    "coinService:addCoins(10)",
    "coinService:addCoins(\"ten\")",
    "coinService:addCoins(20)",
  ].join("\n"),
  ranges: [
    "coinService:addCoins(100)",
    "coinService:addCoins(-5)",
    "coinService:addCoins(250)",
  ].join("\n"),
  permission: [
    "coinService:addCoins(10)",
    "coinService:addCoins(50)",
  ].join("\n"),
};

const editor = document.getElementById("scriptEditor");
const picker = document.getElementById("examplePicker");
const policyPicker = document.getElementById("policyPicker");
const playerPicker = document.getElementById("playerPicker");
const rateLimitInput = document.getElementById("rateLimitInput");
const runButton = document.getElementById("runButton");
const resetButton = document.getElementById("resetButton");
const errorOutput = document.getElementById("editorError");
const runtimeState = document.getElementById("runtimeState");
const acceptedCount = document.getElementById("acceptedCount");
const rejectedCount = document.getElementById("rejectedCount");
const coinCount = document.getElementById("coinCount");
const vaultCount = document.getElementById("vaultCount");
const currentRequest = document.getElementById("currentRequest");
const results = document.getElementById("results");
const quickButtons = Array.from(document.querySelectorAll("[data-amount]"));
const steps = Array.from(document.querySelectorAll(".pipeline-step"));

let runVersion = 0;
let running = false;
let model = createModel();

function createModel() {
  return {
    coins: 0,
    accepted: 0,
    rejected: 0,
    rateConsumed: false,
  };
}

function wait(milliseconds) {
  return new Promise(function(resolve) {
    window.setTimeout(resolve, milliseconds);
  });
}

function parseRequests(source) {
  const requests = [];
  source.split(/\r?\n/).forEach(function(rawLine, index) {
    const line = rawLine.replace(/--.*$/, "").trim();
    if (!line) {
      return;
    }
    const match = line.match(/^coinService:addCoins\((?:(-?\d+(?:\.\d+)?)|"([^"]*)")\)$/);
    if (!match) {
      throw new Error("Line " + (index + 1) + ": use coinService:addCoins(value)");
    }
    requests.push({
      value: match[1] !== undefined ? Number(match[1]) : match[2],
      display: match[1] !== undefined ? match[1] : '"' + match[2] + '"',
      line: index + 1,
    });
  });
  if (requests.length === 0) {
    throw new Error("Add at least one coinService:addCoins call.");
  }
  return requests;
}

function renderMetrics() {
  acceptedCount.textContent = String(model.accepted);
  rejectedCount.textContent = String(model.rejected);
  coinCount.textContent = String(model.coins);
  vaultCount.textContent = String(model.coins);
}

function resetPipeline() {
  steps.forEach(function(step) {
    step.classList.remove("is-active", "is-pass", "is-fail");
  });
}

async function visitStep(name, version) {
  if (version !== runVersion) {
    return false;
  }
  const step = document.querySelector('[data-step="' + name + '"]');
  step.classList.add("is-active");
  await wait(240);
  if (version !== runVersion) {
    return false;
  }
  step.classList.remove("is-active");
  step.classList.add("is-pass");
  return true;
}

async function failStep(name, version) {
  if (version !== runVersion) {
    return;
  }
  const step = document.querySelector('[data-step="' + name + '"]');
  step.classList.add("is-active");
  await wait(240);
  if (version !== runVersion) {
    return;
  }
  step.classList.remove("is-active");
  step.classList.add("is-fail");
}

function addResult(request, accepted, message) {
  const item = document.createElement("li");
  item.className = accepted ? "accepted" : "rejected";
  const heading = document.createElement("strong");
  heading.textContent = "addCoins(" + request.display + ") " + (accepted ? "resolved" : "rejected");
  const detail = document.createElement("span");
  detail.textContent = message;
  item.append(heading, detail);
  results.appendChild(item);
  results.scrollTop = results.scrollHeight;
}

function permissionAllowed() {
  if (policyPicker.value === "deny") {
    return false;
  }
  if (policyPicker.value === "vip") {
    return playerPicker.value === "vip";
  }
  return true;
}

function reject(request, message) {
  model.rejected += 1;
  addResult(request, false, message);
  renderMetrics();
}

async function executeRequest(request, version) {
  resetPipeline();
  currentRequest.textContent = "coinService:addCoins(" + request.display + ")";

  if (!await visitStep("proxy", version)) {
    return;
  }

  if (typeof request.value !== "number") {
    await failStep("contract", version);
    if (version !== runVersion) {
      return;
    }
    reject(request, "TYPE_MISMATCH: expected number, received string");
    await failStep("promise", version);
    return;
  }
  if (!await visitStep("contract", version)) {
    return;
  }

  if (!permissionAllowed()) {
    await failStep("policy", version);
    if (version !== runVersion) {
      return;
    }
    reject(request, "FORBIDDEN: permission policy denied this player");
    await failStep("promise", version);
    return;
  }
  if (rateLimitInput.checked && model.rateConsumed) {
    await failStep("policy", version);
    if (version !== runVersion) {
      return;
    }
    reject(request, "RATE_LIMITED: sliding-window budget exhausted");
    await failStep("promise", version);
    return;
  }
  if (!await visitStep("policy", version)) {
    return;
  }
  if (rateLimitInput.checked) {
    model.rateConsumed = true;
  }

  if (request.value <= 0 || request.value > 100) {
    await failStep("handler", version);
    if (version !== runVersion) {
      return;
    }
    reject(request, "SERVICE_RULE: amount must be between 1 and 100");
    await failStep("promise", version);
    return;
  }
  if (!await visitStep("handler", version)) {
    return;
  }

  model.coins += request.value;
  if (!await visitStep("state", version)) {
    return;
  }
  model.accepted += 1;
  renderMetrics();

  if (!await visitStep("promise", version)) {
    return;
  }
  addResult(request, true, "Resolved with authoritative total " + model.coins);
}

function setRuntime(label, stateClass) {
  runtimeState.textContent = label;
  runtimeState.className = "runtime-state" + (stateClass ? " " + stateClass : "");
}

function setControlsDisabled(disabled) {
  running = disabled;
  runButton.disabled = disabled;
  quickButtons.forEach(function(button) {
    button.disabled = disabled;
  });
}

async function runRequests(requests) {
  if (running) {
    return;
  }
  const version = ++runVersion;
  model.rateConsumed = false;
  errorOutput.textContent = "";
  results.replaceChildren();
  setControlsDisabled(true);
  setRuntime("In flight", "is-running");

  try {
    for (const request of requests) {
      await executeRequest(request, version);
      if (version !== runVersion) {
        return;
      }
      await wait(280);
    }
    if (version === runVersion) {
      currentRequest.textContent = "No request in flight";
      setRuntime("Complete", "is-complete");
    }
  } finally {
    if (version === runVersion) {
      setControlsDisabled(false);
    }
  }
}

function runEditor() {
  let requests;
  try {
    requests = parseRequests(editor.value);
  } catch (error) {
    errorOutput.textContent = error.message;
    setRuntime("Needs attention", "");
    return;
  }
  runRequests(requests);
}

function loadExample(name) {
  ++runVersion;
  editor.value = examples[name];
  errorOutput.textContent = "";
  setControlsDisabled(false);
  setRuntime("Ready", "");
  resetPipeline();
  currentRequest.textContent = "No request in flight";

  if (name === "permission") {
    policyPicker.value = "vip";
    playerPicker.value = "standard";
  } else {
    policyPicker.value = "allow";
    playerPicker.value = "standard";
  }
  rateLimitInput.checked = false;
}

function resetState() {
  ++runVersion;
  model = createModel();
  results.replaceChildren();
  errorOutput.textContent = "";
  resetPipeline();
  renderMetrics();
  setControlsDisabled(false);
  setRuntime("Ready", "");
  currentRequest.textContent = "No request in flight";
}

picker.addEventListener("change", function() {
  loadExample(picker.value);
});

runButton.addEventListener("click", runEditor);
resetButton.addEventListener("click", resetState);

quickButtons.forEach(function(button) {
  button.addEventListener("click", function() {
    const value = Number(button.dataset.amount);
    runRequests([{ value: value, display: String(value), line: 0 }]);
  });
});

loadExample("accepted");
renderMetrics();
