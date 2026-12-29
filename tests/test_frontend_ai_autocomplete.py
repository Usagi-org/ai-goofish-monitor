from pathlib import Path
import re


VIEWS = Path(__file__).resolve().parents[1] / "web-ui" / "src" / "views"


def input_tag(view: str, model: str) -> str:
    markup = (VIEWS / view).read_text(encoding="utf-8")
    matches = re.findall(r"<Input\b[^>]*>", markup)
    return next(tag for tag in matches if f'v-model="{model}"' in tag)


def test_ai_settings_do_not_advertise_login_fields():
    for field, hint in (
        ("OPENAI_BASE_URL", "off"),
        ("OPENAI_API_KEY", "new-password"),
        ("OPENAI_MODEL_NAME", "off"),
        ("PROXY_URL", "off"),
    ):
        tag = input_tag("SettingsView.vue", f"aiSettings.{field}")
        assert f'name="ai-{field.lower().replace("_", "-")}"' in tag
        assert f'autocomplete="{hint}"' in tag
    assert 'type="password"' in input_tag("SettingsView.vue", "aiSettings.OPENAI_API_KEY")


def test_login_advertises_its_actual_credential_fields():
    assert 'autocomplete="username"' in input_tag("LoginView.vue", "username")
    assert 'autocomplete="current-password"' in input_tag("LoginView.vue", "password")
