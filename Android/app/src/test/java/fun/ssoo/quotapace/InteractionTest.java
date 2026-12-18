package fun.ssoo.quotapace;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import org.junit.Test;
import static org.junit.Assert.*;

public final class InteractionTest {
    private String file(String name) throws Exception {
        File directory = new File("src/main/java/fun/ssoo/quotapace");
        return new String(Files.readAllBytes(new File(directory, name + ".java").toPath()), StandardCharsets.UTF_8);
    }

    @Test public void selectionAndPressDoNotDependOnTheSystemListSelector() throws Exception {
        File src = new File("src/main/java/fun/ssoo/quotapace");
        for (String file : new String[]{"Screen.java", "MainActivity.java", "SettingsPanel.java"}) {
            String code = new String(Files.readAllBytes(new File(src, file).toPath()), StandardCharsets.UTF_8);
            assertFalse(file + " inherits the device's selected and pressed backgrounds",
                    code.contains("android.R.drawable.list_selector_background"));
        }
    }
    @Test public void allowScreenshots() throws Exception {
        String main = file("MainActivity");
        assertTrue("window blocks screenshots", !main.contains("FLAG_SECURE"));
    }
    @Test public void refreshWithoutReplacingTheScreen() throws Exception {
        String main = file("MainActivity");
        assertTrue("refresh rebuilds the entire page", !main.substring(main.indexOf("private void refresh()"), main.indexOf("private int scrollPosition")).contains("render(true)"));
    }
    @Test public void connectionKeyboardOffersNext() throws Exception {
        String main = file("MainActivity");
        assertTrue("no Next on the server address", main.contains("IME_ACTION_NEXT"));
    }
    @Test public void thereIsAnUnsavedEditExit() throws Exception {
        String main = file("MainActivity");
        assertTrue("no draft exit choice", file("SettingsPanel").contains("继续编辑"));
    }
    @Test public void pickerContainsMoreThanNames() throws Exception {
        String main = file("MainActivity");
        assertTrue("picker is only a list of names", !main.contains(".setItems(labels,"));
    }

    @Test public void oneDestinationPerProvider() throws Exception {
        String code = file("MainActivity");
        for (String obsolete : new String[]{"insideClaude", "showFable", "toggle(\"wallet\")", "claudeExpanded"})
            assertFalse("obsolete secondary route: " + obsolete, code.contains(obsolete));
    }

    @Test public void settingsUseNativeBackAndFormActions() throws Exception {
        String code = file("SettingsPanel");
        for (String redundant : new String[]{"完成", "本机设置", "服务器设置"})
            assertFalse("redundant settings control: " + redundant, code.contains("\"" + redundant + "\""));
        assertTrue(code.contains("\"保存\"") && code.contains("\"取消\""));
        for (String control : new String[]{"上限", "Gemini 上限", "5 小时额度（%）", "每周额度（%）"})
            assertTrue("missing Gemini cap control: " + control, code.contains("\"" + control + "\""));
        assertFalse(code.contains("账号上限"));
    }
}
