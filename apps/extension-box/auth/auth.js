// Auth Page Script

const tabs = document.querySelectorAll('.auth-tab');
const loginForm = document.getElementById('login-form');
const registerForm = document.getElementById('register-form');
const errorEl = document.getElementById('auth-error');
const successEl = document.getElementById('auth-success');
const backLink = document.getElementById('back-link');

// Tab switching
tabs.forEach(tab => {
  tab.addEventListener('click', () => {
    const tabName = tab.dataset.tab;
    
    tabs.forEach(t => t.classList.remove('active'));
    tab.classList.add('active');
    
    if (tabName === 'login') {
      loginForm.classList.add('active');
      registerForm.classList.remove('active');
    } else {
      loginForm.classList.remove('active');
      registerForm.classList.add('active');
    }
    
    hideMessages();
  });
});

// Login
loginForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  hideMessages();
  
  const email = document.getElementById('login-email').value.trim();
  const password = document.getElementById('login-password').value;
  const btn = document.getElementById('login-btn');
  
  btn.disabled = true;
  btn.textContent = 'Вход...';
  
  try {
    const response = await chrome.runtime.sendMessage({
      type: 'AUTH_SIGN_IN',
      email,
      password
    });
    
    if (response.success) {
      showSuccess('Вход выполнен!');
      setTimeout(() => {
        window.close();
      }, 500);
    } else {
      showError(response.error || 'Ошибка входа');
    }
  } catch (err) {
    showError(err.message || 'Ошибка соединения');
  } finally {
    btn.disabled = false;
    btn.textContent = 'Войти';
  }
});

// Register
registerForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  hideMessages();
  
  const email = document.getElementById('register-email').value.trim();
  const password = document.getElementById('register-password').value;
  const passwordConfirm = document.getElementById('register-password-confirm').value;
  const btn = document.getElementById('register-btn');
  
  if (password !== passwordConfirm) {
    showError('Пароли не совпадают');
    return;
  }
  
  btn.disabled = true;
  btn.textContent = 'Регистрация...';
  
  try {
    const response = await chrome.runtime.sendMessage({
      type: 'AUTH_SIGN_UP',
      email,
      password
    });
    
    if (response.success) {
      if (response.error) {
        // Email confirmation required
        showSuccess(response.error);
      } else {
        showSuccess('Регистрация успешна!');
        setTimeout(() => {
          window.close();
        }, 500);
      }
    } else {
      showError(response.error || 'Ошибка регистрации');
    }
  } catch (err) {
    showError(err.message || 'Ошибка соединения');
  } finally {
    btn.disabled = false;
    btn.textContent = 'Зарегистрироваться';
  }
});

// Back link
backLink.addEventListener('click', () => {
  window.close();
});

function showError(message) {
  errorEl.textContent = message;
  errorEl.classList.add('visible');
  successEl.classList.remove('visible');
}

function showSuccess(message) {
  successEl.textContent = message;
  successEl.classList.add('visible');
  errorEl.classList.remove('visible');
}

function hideMessages() {
  errorEl.classList.remove('visible');
  successEl.classList.remove('visible');
}
