"""Browser regression against the published Echo Flutter bundle using a disposable account."""

# ruff: noqa: I001

import re
import secrets
import uuid

from playwright.sync_api import sync_playwright


SITE = "https://echo-app-guide.lunarguide1.chatgpt.site"


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(
        channel="chrome",
        headless=True,
        args=["--no-sandbox"],
    )
    context = browser.new_context(viewport={"width": 1100, "height": 950})
    page = context.new_page()
    page.set_default_timeout(25_000)
    email = f"echo-webcheck-{uuid.uuid4().hex}@example.com"
    password = f"Qa9.{secrets.token_hex(15)}"
    state = {}

    def response_handler(response):
        path = response.url.split("?")[0]
        if "/api/v1/auth/" not in path or response.request.method != "POST":
            return

        print(
            response.request.method,
            path.rsplit("/api/v1/", 1)[1],
            response.status,
            flush=True,
        )
        if response.ok and ("/login/" in path or "/register/" in path):
            body = response.json()
            state.update(
                token=body["access"],
                uid=body["user"]["id"],
                last_action=path,
            )

    page.on("response", response_handler)

    def button(name):
        semantic_button = page.locator("flt-semantics[role=button]").filter(
            has_text=re.compile("^" + re.escape(name) + "$")
        )
        native_button = page.get_by_role("button", name=name, exact=True)
        return semantic_button.or_(native_button).first

    def enter_credentials():
        password_visibility_button = button("Show password")
        password_visibility_button.wait_for(state="visible")
        page.wait_for_timeout(500)
        bounds = password_visibility_button.bounding_box()
        x = bounds["x"] - 120
        y = bounds["y"] + bounds["height"] / 2

        page.mouse.click(x, y - 64)
        page.keyboard.insert_text(email)
        page.mouse.click(x, y)
        page.keyboard.insert_text(password)

    try:
        page.goto(SITE + "/app/", wait_until="domcontentloaded", timeout=120_000)
        page.locator("flt-semantics-placeholder").evaluate(
            "(element) => element.click()",
            timeout=90_000,
        )
        print("Onboarding", flush=True)
        button("Skip").click()
        print("Selecting registration", flush=True)
        button("Create an account").click()
        print("Entering details", flush=True)
        enter_credentials()
        button("Create account").click()
        button("Skip for now").click(timeout=120_000)
        print("Signup confirmed; testing logout", flush=True)

        owner_id = state["uid"]
        you_tab = page.get_by_text(re.compile(r"^You\\s+Tab 5 of 5$")).last
        you_tab.click(timeout=120_000)
        for _ in range(12):
            if button("Sign out").count():
                break
            page.mouse.move(820, 700)
            page.mouse.wheel(0, 800)
            page.wait_for_timeout(250)

        button("Sign out").click()
        button("Confirm").click()
        button("Sign in").wait_for(timeout=120_000)
        enter_credentials()
        button("Sign in").click()
        page.get_by_text(re.compile(r"^You\\s+Tab 5 of 5$")).last.wait_for(
            timeout=120_000
        )
        assert owner_id == state.get("uid")
        assert state["last_action"].endswith("/login/")
        print(
            "Website signup, logout and password re-entry verified for the same account.",
            flush=True,
        )
    except Exception as error:
        # Record controls and HTTP outcomes only. Never record field values or tokens.
        print(
            type(error).__name__,
            str(error).split("Call log:")[0][:380],
            flush=True,
        )
        visible_controls = page.locator("flt-semantics").evaluate_all(
            "elements => elements.map(element => ["
            "element.getAttribute('role'), "
            "(element.getAttribute('aria-label') || element.textContent || '').slice(0, 75)"
            "]).filter(item => item[0] || item[1]).slice(-35)"
        )
        print("Visible buttons:", visible_controls, flush=True)
        raise SystemExit(1)
    finally:
        if state.get("token"):
            try:
                result = context.request.post(
                    SITE + "/api/v1/auth/account/deactivate/",
                    data={"password": password},
                    headers={"Authorization": "Bearer " + state["token"]},
                    timeout=90_000,
                )
                print("Disposable account cleanup", result.status, flush=True)
            except Exception:
                print(
                    "Disposable account cleanup could not be confirmed.",
                    flush=True,
                )
        browser.close()
