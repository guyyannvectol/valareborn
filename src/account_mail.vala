namespace ValaReborn {
    /** Optional delivery of account codes through a local sendmail-compatible relay. */
    public class PublicAccountMailer : Object {
        private const uint MAX_DELIVERIES = 8;
        private string executable;
        private string sender;
        private uint delivering;

        public PublicAccountMailer (string executable, string sender) throws IOError {
            string? address = PublicAccountStore.normalize_email (sender);
            if (address == null || !Path.is_absolute (executable) || !FileUtils.test (executable, FileTest.IS_EXECUTABLE))
                throw new IOError.INVALID_ARGUMENT ("Adresse d’expédition ou programme sendmail invalide");
            this.executable = executable;
            this.sender = address;
        }

        public async void send_verification (string email, string code) throws Error {
            yield send (email, code, "Verification de votre adresse",
                "Saisissez ce code pour verifier votre adresse :");
        }

        public async void send_reset (string email, string code) throws Error {
            yield send (email, code, "Reinitialisation du mot de passe",
                "Saisissez ce code pour reinitialiser votre mot de passe :");
        }

        private async void send (string email, string code, string subject, string instruction) throws Error {
            string? address = PublicAccountStore.normalize_email (email);
            if (address == null || !valid_token (code))
                throw new IOError.INVALID_ARGUMENT ("Destinataire ou code invalide");
            if (delivering >= MAX_DELIVERIES)
                throw new IOError.BUSY ("Service d’e-mail occupé");
            var relay = new Subprocess.newv ({ executable, "-i", "-t" },
                SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
            string message = "From: <%s>\nTo: <%s>\nSubject: %s\nMIME-Version: 1.0\n"
                + "Content-Type: text/plain; charset=us-ascii\nAuto-Submitted: auto-generated\n\n%s\n\n%s\n";
            var cancel = new Cancellable ();
            uint timeout = Timeout.add_seconds (10, () => {
                relay.force_exit ();
                cancel.cancel ();
                return Source.CONTINUE;
            });
            delivering++;
            try {
                yield relay.communicate_utf8_async (message.printf (sender, address, subject, instruction, code),
                    cancel, null, null);
                if (!relay.get_successful ())
                    throw new IOError.FAILED ("Le relais a refusé le message");
            } finally {
                Source.remove (timeout);
                delivering--;
            }
        }
    }
}
