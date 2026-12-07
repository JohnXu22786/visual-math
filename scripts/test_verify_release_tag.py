import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("verify-release-tag.sh")
AUTHORIZED_TAG_FIXTURE = Path(__file__).with_name("testdata") / "authorized-release-tag"
AUTHORIZED_TAG_OBJECT_SHA = "214a53c81398605e3b58bf14f92657865599c86f"
AUTHORIZED_TAGGER = "110079544+JohnXu22786@users.noreply.github.com"


def run(command, **kwargs):
    return subprocess.run(command, check=True, text=True, capture_output=True, **kwargs).stdout


class VerifyReleaseTagTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture_directory = tempfile.TemporaryDirectory()
        cls.fixture_root = Path(cls.fixture_directory.name)
        cls.gnupg_home = cls.fixture_root / "gnupg"
        cls.gnupg_home.mkdir(mode=0o700)
        key_parameters = cls.fixture_root / "other-signer-key"
        key_parameters.write_text(
            "Key-Type: eddsa\n"
            "Key-Curve: ed25519\n"
            "Key-Usage: sign\n"
            "Name-Real: Other Signer\n"
            "Name-Email: other@example.com\n"
            "Expire-Date: 0\n"
            "%no-protection\n"
            "%commit\n"
        )
        run(["gpg", "--batch", "--homedir", str(cls.gnupg_home), "--generate-key", str(key_parameters)])
        cls.git_repository = cls.fixture_root / "other-signer-repository"
        cls.git_repository.mkdir()
        run(["git", "init", "-q", str(cls.git_repository)])
        run(["git", "-C", str(cls.git_repository), "config", "user.name", "John Tsui"])
        run(["git", "-C", str(cls.git_repository), "config", "user.email", AUTHORIZED_TAGGER])
        run(["git", "-C", str(cls.git_repository), "config", "user.signingkey", "other@example.com"])
        (cls.git_repository / "file.txt").write_text("release\n")
        run(["git", "-C", str(cls.git_repository), "add", "file.txt"])
        run(["git", "-C", str(cls.git_repository), "commit", "-qm", "fixture"])
        environment = os.environ | {"GNUPGHOME": str(cls.gnupg_home)}
        run(
            ["git", "-C", str(cls.git_repository), "-c", "gpg.program=gpg", "tag", "-s", "v1.2.3", "-m", "fixture"],
            env=environment,
        )
        cls.other_signer_tag = run(
            ["git", "-C", str(cls.git_repository), "cat-file", "tag", "v1.2.3"], env=environment
        )
        cls.other_signer_commit = run(
            ["git", "-C", str(cls.git_repository), "rev-parse", "v1.2.3^{}"], env=environment
        ).strip()

    @classmethod
    def tearDownClass(cls):
        cls.fixture_directory.cleanup()

    def local_authorized_tag(self):
        tag_data = AUTHORIZED_TAG_FIXTURE.read_text()
        object_sha = AUTHORIZED_TAG_OBJECT_SHA
        commit_sha = tag_data.splitlines()[0].removeprefix("object ")
        return tag_data, object_sha, commit_sha

    def run_verifier(self, scenario, *, tag_data=None, tag_object_sha=None, target_commit=None, checked_out_commit=None, include_key=True):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_directory = root / "bin"
            scripts_directory = root / "scripts"
            bin_directory.mkdir()
            scripts_directory.mkdir()
            verifier = scripts_directory / "verify-release-tag.sh"
            shutil.copy2(SCRIPT, verifier)
            verifier.chmod(0o755)
            if include_key:
                if scenario == "other-signer":
                    alternate_key = subprocess.run(
                        ["gpg", "--homedir", str(self.gnupg_home), "--armor", "--export", "other@example.com"],
                        check=True,
                        capture_output=True,
                    ).stdout
                    (scripts_directory / "authorized-release-signer.asc").write_bytes(alternate_key)
                else:
                    shutil.copy2(SCRIPT.with_name("authorized-release-signer.asc"), scripts_directory)

            if tag_data is None or tag_object_sha is None or target_commit is None:
                authorized_data, authorized_object_sha, authorized_commit = self.local_authorized_tag()
                tag_data = tag_data or authorized_data
                tag_object_sha = tag_object_sha or authorized_object_sha
                target_commit = target_commit or authorized_commit
            checked_out_commit = checked_out_commit or target_commit
            tag_data_file = root / "tag-data"
            tag_data_file.write_text(tag_data)
            fake_gh = bin_directory / "gh"
            fake_gh.write_text(
                "#!/usr/bin/env bash\n"
                "if [[ \"$1\" == api && \"$2\" == repos/owner/repo/git/ref/tags/v1.2.3 ]]; then\n"
                "  if [[ \"$VERIFY_SCENARIO\" == lightweight ]]; then exit 0; fi\n"
                "  printf '%s\\n' \"$API_TAG_OBJECT_SHA\"\n"
                "elif [[ \"$1\" == api && \"$2\" == repos/owner/repo/git/tags/* ]]; then\n"
                "  case \"$VERIFY_SCENARIO\" in\n"
                "    unverified) printf 'false\\tcommit\\t%s\\t%s\\n' \"$TARGET_COMMIT\" \"$AUTHORIZED_TAGGER\" ;;\n"
                "    non-commit) printf 'true\\ttag\\t%s\\t%s\\n' \"$TARGET_COMMIT\" \"$AUTHORIZED_TAGGER\" ;;\n"
                "    different-target) printf 'true\\tcommit\\tdifferent-target\\t%s\\n' \"$AUTHORIZED_TAGGER\" ;;\n"
                "    *) printf 'true\\tcommit\\t%s\\t%s\\n' \"$TARGET_COMMIT\" \"$AUTHORIZED_TAGGER\" ;;\n"
                "  esac\n"
                "else\n"
                "  exit 2\n"
                "fi\n"
            )
            fake_gh.chmod(0o755)
            fake_git = bin_directory / "git"
            fake_git.write_text(
                "#!/usr/bin/env bash\n"
                "if [[ \"$1\" == rev-parse && \"$2\" == --verify && \"$3\" == refs/tags/v1.2.3 ]]; then\n"
                "  printf '%s\\n' \"$LOCAL_TAG_OBJECT_SHA\"\n"
                "elif [[ \"$1\" == rev-parse && \"$2\" == HEAD ]]; then\n"
                "  printf '%s\\n' \"$CHECKED_OUT_COMMIT\"\n"
                "elif [[ \"$1\" == cat-file && \"$2\" == tag && \"$3\" == \"$LOCAL_TAG_OBJECT_SHA\" ]]; then\n"
                "  cat \"$TAG_DATA_FILE\"\n"
                "else\n"
                "  exit 2\n"
                "fi\n"
            )
            fake_git.chmod(0o755)
            github_output = root / "github-output"
            environment = os.environ | {
                "GITHUB_REPOSITORY": "owner/repo",
                "GITHUB_OUTPUT": str(github_output),
                "VERIFY_SCENARIO": scenario,
                "CHECKED_OUT_COMMIT": checked_out_commit,
                "API_TAG_OBJECT_SHA": tag_object_sha if scenario != "tag-mismatch" else "different-tag-object",
                "LOCAL_TAG_OBJECT_SHA": tag_object_sha,
                "TARGET_COMMIT": target_commit,
                "AUTHORIZED_TAGGER": AUTHORIZED_TAGGER,
                "TAG_DATA_FILE": str(tag_data_file),
                "PATH": f"{bin_directory}:{os.environ['PATH']}",
            }
            if scenario == "other-signer":
                tag_data_file.write_text(self.other_signer_tag)
                environment["CHECKED_OUT_COMMIT"] = self.other_signer_commit
                environment["TARGET_COMMIT"] = self.other_signer_commit
            result = subprocess.run(
                [str(verifier), "v1.2.3"],
                env=environment,
                capture_output=True,
                text=True,
                check=False,
            )
            return result, github_output.read_text() if github_output.exists() else ""

    def test_accepts_tag_signed_by_pinned_subkey(self):
        result, output = self.run_verifier("authorized")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(output, f"commit={self.local_authorized_tag()[2]}\n")

    def test_rejects_valid_different_signer_even_with_authorized_tagger_email(self):
        result, output = self.run_verifier("other-signer", tag_data=self.other_signer_tag)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not signed by the authorized release key", result.stdout)
        self.assertEqual(output, "")

    def test_rejects_invalid_signature(self):
        tag_data, object_sha, commit_sha = self.local_authorized_tag()
        invalid_tag_data = tag_data.replace("Release v0.1.5", "Release tampered")
        result, output = self.run_verifier(
            "invalid-signature", tag_data=invalid_tag_data, tag_object_sha=object_sha, target_commit=commit_sha
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not have a valid signature", result.stdout)
        self.assertEqual(output, "")

    def test_rejects_missing_signature(self):
        tag_data, object_sha, commit_sha = self.local_authorized_tag()
        unsigned_tag_data = tag_data.split("-----BEGIN PGP SIGNATURE-----", 1)[0]
        result, output = self.run_verifier(
            "missing-signature", tag_data=unsigned_tag_data, tag_object_sha=object_sha, target_commit=commit_sha
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not have a valid signature", result.stdout)
        self.assertEqual(output, "")

    def test_rejects_missing_pinned_public_key(self):
        result, output = self.run_verifier("authorized", include_key=False)

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("authorized release signer key is unavailable", result.stdout)
        self.assertEqual(output, "")

    def test_rejects_github_tag_object_mismatch(self):
        result, output = self.run_verifier("tag-mismatch")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match the GitHub tag ref", result.stdout)
        self.assertEqual(output, "")

    def test_rejects_unverified_github_signature(self):
        result, _ = self.run_verifier("unverified")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not have a verified signature", result.stdout)

    def test_rejects_non_commit_tag_target(self):
        result, _ = self.run_verifier("non-commit")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not point directly to a commit", result.stdout)

    def test_rejects_checked_out_source_that_differs_from_signed_tag(self):
        result, _ = self.run_verifier("authorized", checked_out_commit="different-commit")

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match the verified release tag", result.stdout)


if __name__ == "__main__":
    unittest.main()
