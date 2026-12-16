// thinlogin — minimal full-screen RDP login dialog (FLTK 1.3, Xft, UTF-8).
// Prints "user\ndomain\npassword\n" to stdout and exits 0 on login.
// Exit 10 = reboot, 11 = poweroff, 1 = cancelled.
#include <FL/Fl.H>
#include <FL/Fl_Window.H>
#include <FL/Fl_Box.H>
#include <FL/Fl_Input.H>
#include <FL/Fl_Secret_Input.H>
#include <FL/Fl_Return_Button.H>
#include <FL/Fl_Button.H>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

static Fl_Input *in_user, *in_domain;
static Fl_Secret_Input *in_pass;
static int result = 1;

static void on_login(Fl_Widget *, void *) {
    if (!in_user->value()[0]) { Fl::focus(in_user); return; }
    result = 0;
    Fl::first_window()->hide();
}
static void on_exit_code(Fl_Widget *, void *code) {
    result = (int)(long)code;
    Fl::first_window()->hide();
}
// Swallow Escape so the dialog cannot be closed by accident.
static int ignore_escape(int ev) { return ev == FL_SHORTCUT && Fl::event_key() == FL_Escape; }

int main(int argc, char **argv) {
    std::string title = "Remote Desktop", user, domain, msg, server;
    bool ask_domain = true;
    for (int i = 1; i + 1 < argc; i += 2) {
        std::string k = argv[i], v = argv[i + 1];
        if (k == "--title") title = v;
        else if (k == "--user") user = v;
        else if (k == "--domain") domain = v;
        else if (k == "--msg") msg = v;
        else if (k == "--server") server = v;
        else if (k == "--fixed-domain") { domain = v; ask_domain = false; }
    }

    Fl::scheme("gtk+");
    Fl::add_handler(ignore_escape);

    int W = Fl::w(), H = Fl::h();
    Fl_Window win(0, 0, W, H);
    win.border(0);
    win.color(fl_rgb_color(0x1d, 0x2b, 0x3a));

    const int pw = 420, ph = ask_domain ? 330 : 280;
    int px = (W - pw) / 2, py = (H - ph) / 2;
    Fl_Box panel(FL_FLAT_BOX, px, py, pw, ph, nullptr);
    panel.color(fl_rgb_color(0xf2, 0xf2, 0xf2));

    Fl_Box t(px, py + 14, pw, 30, title.c_str());
    t.labelfont(FL_HELVETICA_BOLD); t.labelsize(20);
    std::string sline = server.empty() ? "" : ("Server: " + server);
    Fl_Box s(px, py + 44, pw, 20, sline.c_str());
    s.labelsize(13); s.labelcolor(fl_rgb_color(0x55, 0x55, 0x55));

    int y = py + 80, lx = px + 130, fw = pw - 160;
    in_user = new Fl_Input(lx, y, fw, 30, "User name:"); y += 42;
    in_pass = new Fl_Secret_Input(lx, y, fw, 30, "Password:"); y += 42;
    in_domain = new Fl_Input(lx, y, fw, 30, "Domain:");
    if (ask_domain) y += 42; else in_domain->hide();
    for (Fl_Input *w : {in_user, (Fl_Input *)in_pass, in_domain}) { w->textsize(15); w->labelsize(14); }
    in_user->value(user.c_str());
    in_domain->value(domain.c_str());

    Fl_Box m(px + 10, y, pw - 20, 26, msg.c_str());
    m.labelcolor(FL_RED); m.labelsize(13); m.align(FL_ALIGN_INSIDE | FL_ALIGN_WRAP);
    y += 32;

    Fl_Return_Button ok(px + pw - 150, y, 130, 34, "Log on");
    ok.callback(on_login);
    Fl_Button rb(px + 20, y, 110, 34, "Reboot");
    rb.labelsize(12); rb.callback(on_exit_code, (void *)10L);
    Fl_Button pb(px + 140, y, 110, 34, "Power off");
    pb.labelsize(12); pb.callback(on_exit_code, (void *)11L);

    Fl_Box hint(0, H - 30, W, 24, "Alt+Shift: switch keyboard layout");
    hint.labelsize(12); hint.labelcolor(fl_rgb_color(0xaa, 0xbb, 0xcc));

    win.end();
    win.show();
    Fl::focus(user.empty() ? (Fl_Widget *)in_user : (Fl_Widget *)in_pass);
    Fl::run();

    if (result == 0)
        printf("%s\n%s\n%s\n", in_user->value(), in_domain->value(), in_pass->value());
    return result;
}
