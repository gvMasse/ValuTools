/** @type {import('@commitlint/types').UserConfig} */
export default {
  extends: ['@commitlint/config-conventional'],
  rules: {
    // Allowed commit types
    'type-enum': [
      2, 'always',
      ['feat', 'fix', 'refactor', 'perf', 'style', 'docs', 'chore', 'test', 'revert'],
    ],
    // Scope must be kebab-case when provided
    'scope-case': [2, 'always', 'kebab-case'],
    // Subject line: no case enforcement (WoW addon names break sentence-case)
    'subject-case': [0],
    // No enforced body line length (code snippets in commit bodies)
    'body-max-line-length': [0],
    // Subject must not end with a period
    'subject-full-stop': [2, 'never', '.'],
    // Subject must not be empty
    'subject-empty': [2, 'never'],
    // Type must not be empty
    'type-empty': [2, 'never'],
  },
};
