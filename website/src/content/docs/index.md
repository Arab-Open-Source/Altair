---
title: "Documentation"
nav_title: "Documentation"
description: "The Altair documentation: install, usage, features, the CLI reference and guides."
group: "Getting started"
order: 0
icon: "index"
---

# Documentation

Everything lives here: install once, learn guide by guide, and keep the CLI reference nearby. Use the search (Ctrl K) to jump anywhere.

## Getting started

<div class="doc-cards">
  <a class="doc-card" href="./install.html">
    <h3>Install</h3>
    <p>Download and set up Altair on Linux, macOS or Windows.</p>
  </a>
  <a class="doc-card" href="./usage.html">
    <h3>Usage</h3>
    <p>Create a project, generate a scaffold and run the server.</p>
  </a>
  <a class="doc-card" href="./update.html">
    <h3>Updating</h3>
    <p>Keep the <code>altair</code> binary and a project's framework copy current.</p>
  </a>
</div>

## Guides

<div class="doc-cards">
  <a class="doc-card" href="./routing.html">
    <h3>Routing</h3>
    <p>Routes, parameters, resources, helpers and redirects.</p>
  </a>
  <a class="doc-card" href="./controllers.html">
    <h3>Controllers</h3>
    <p>Actions, typed parameters, rendering and templates.</p>
  </a>
  <a class="doc-card" href="./views.html">
    <h3>Views</h3>
    <p>ECR templates, escaping, layouts, partials, helpers and the form builder.</p>
  </a>
  <a class="doc-card" href="./record.html">
    <h3>Record (ORM)</h3>
    <p>Models, migrations, validations, callbacks and associations.</p>
  </a>
  <a class="doc-card" href="./sessions.html">
    <h3>Sessions and auth</h3>
    <p>Signed-cookie sessions, flash, CSRF and login helpers.</p>
  </a>
  <a class="doc-card" href="./configuration.html">
    <h3>Configuration</h3>
    <p><code>.env</code>, <code>config/database.yml</code> and typed per-environment settings.</p>
  </a>
  <a class="doc-card" href="./security.html">
    <h3>Security</h3>
    <p>Cookies, CSRF, password hashing and reset, JWT, CORS, rate limits, upload caps and log redaction.</p>
  </a>
  <a class="doc-card" href="./mail.html">
    <h3>Mail</h3>
    <p>Deliver messages with Test, File or SMTP adapters; backs the generated password-reset flow.</p>
  </a>
  <a class="doc-card" href="./webhooks.html">
    <h3>Webhooks</h3>
    <p>Verify signed deliveries in constant time with a five-minute tolerance and replay protection.</p>
  </a>
  <a class="doc-card" href="./uploads.html">
    <h3>Uploads</h3>
    <p>Multipart file uploads through <code>params</code>.</p>
  </a>
  <a class="doc-card" href="./console.html">
    <h3>Console</h3>
    <p>Development console: boot banner, request log and slow-request highlighting.</p>
  </a>
  <a class="doc-card" href="./testing.html">
    <h3>Testing</h3>
    <p>Testing Altair applications with <code>Altair::Test</code> helpers.</p>
  </a>
</div>

## Production

<div class="doc-cards">
  <a class="doc-card" href="./deployment.html">
    <h3>Deployment</h3>
    <p>Generated Dockerfile and Compose files, non-root runtime, health check and explicit migrations.</p>
  </a>
  <a class="doc-card" href="./read_replicas.html">
    <h3>Read replicas</h3>
    <p>Route clean SELECTs to a replica while writes stay on the primary. Experimental.</p>
  </a>
  <a class="doc-card" href="./observability.html">
    <h3>Observability</h3>
    <p><code>/health</code>, Prometheus <code>/metrics</code>, structured logs and request ids.</p>
  </a>
  <a class="doc-card" href="./docs_and_examples.html">
    <h3>Offline docs and examples</h3>
    <p><code>altair docs</code>, <code>altair examples</code> and the curated offline bundle.</p>
  </a>
</div>

## Reference

<div class="doc-cards">
  <a class="doc-card" href="./features.html">
    <h3>What is implemented</h3>
    <p>The current state of the framework, phase by phase.</p>
  </a>
  <a class="doc-card" href="./cli.html">
    <h3>CLI reference</h3>
    <p>Every command and generator.</p>
  </a>
  <a class="doc-card" href="./benchmarks.html">
    <h3>Benchmarks</h3>
    <p>Altair vs Express, Fiber and a Ruby full-stack app under real HTTP load.</p>
  </a>
</div>

## Contribute

Altair is open source. Source code, issues and releases live on [GitHub](https://github.com/Arab-Open-Source/Altair).
