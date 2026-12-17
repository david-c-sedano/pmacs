// ===== Navigation =====
document.addEventListener('DOMContentLoaded', () => {
    // Handle sidebar navigation
    const navLinks = document.querySelectorAll('.nav-link');
    const sections = document.querySelectorAll('.section[id], .hero[id]');
    
    // Update active nav link on scroll
    function updateActiveNav() {
        const scrollPos = window.scrollY + 100;
        
        sections.forEach(section => {
            const top = section.offsetTop;
            const height = section.offsetHeight;
            const id = section.getAttribute('id');
            
            if (scrollPos >= top && scrollPos < top + height) {
                navLinks.forEach(link => {
                    link.classList.remove('active');
                    if (link.getAttribute('href') === `#${id}`) {
                        link.classList.add('active');
                    }
                });
            }
        });
    }
    
    window.addEventListener('scroll', updateActiveNav);
    updateActiveNav();
    
    // Smooth scroll for nav links
    navLinks.forEach(link => {
        link.addEventListener('click', (e) => {
            e.preventDefault();
            const targetId = link.getAttribute('href');
            const targetSection = document.querySelector(targetId);
            
            if (targetSection) {
                targetSection.scrollIntoView({
                    behavior: 'smooth',
                    block: 'start'
                });
            }
        });
    });
});

// ===== Copy Code =====
function copyCode(button) {
    const codeBlock = button.closest('.code-block');
    const code = codeBlock.querySelector('code').textContent;
    
    navigator.clipboard.writeText(code).then(() => {
        const originalText = button.textContent;
        button.textContent = 'Copied!';
        button.style.color = '#10b981';
        
        setTimeout(() => {
            button.textContent = originalText;
            button.style.color = '';
        }, 2000);
    });
}

// ===== Search =====
document.addEventListener('DOMContentLoaded', () => {
    const searchInput = document.querySelector('.search-input');
    const searchShortcut = document.querySelector('.search-shortcut');
    
    // Focus search on Cmd/Ctrl + K
    document.addEventListener('keydown', (e) => {
        if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
            e.preventDefault();
            searchInput.focus();
        }
        
        // Press Escape to clear search
        if (e.key === 'Escape' && document.activeElement === searchInput) {
            searchInput.blur();
            searchInput.value = '';
            clearSearch();
        }
    });
    
    // Simple search functionality
    let searchResults = [];
    let currentResult = -1;
    
    function performSearch(query) {
        if (!query) {
            clearSearch();
            return;
        }
        
        // Clear previous highlights
        clearSearch();
        
        // Search in content
        const content = document.querySelector('.content-wrapper');
        const walker = document.createTreeWalker(
            content,
            NodeFilter.SHOW_TEXT,
            null,
            false
        );
        
        const nodes = [];
        let node;
        while (node = walker.nextNode()) {
            if (node.textContent.toLowerCase().includes(query.toLowerCase())) {
                nodes.push(node);
            }
        }
        
        // Highlight matches
        nodes.forEach(node => {
            const parent = node.parentElement;
            if (parent && !parent.closest('.code-block')) {
                const text = node.textContent;
                const regex = new RegExp(`(${escapeRegex(query)})`, 'gi');
                const highlighted = text.replace(regex, '<mark class="search-highlight">$1</mark>');
                
                if (highlighted !== text) {
                    const span = document.createElement('span');
                    span.innerHTML = highlighted;
                    parent.replaceChild(span, node);
                }
            }
        });
        
        // Scroll to first result
        const firstMark = document.querySelector('.search-highlight');
        if (firstMark) {
            firstMark.scrollIntoView({
                behavior: 'smooth',
                block: 'center'
            });
        }
    }
    
    function clearSearch() {
        const highlights = document.querySelectorAll('.search-highlight');
        highlights.forEach(mark => {
            const parent = mark.parentElement;
            if (parent) {
                parent.replaceChild(document.createTextNode(mark.textContent), mark);
                parent.normalize();
            }
        });
    }
    
    function escapeRegex(string) {
        return string.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    }
    
    let searchTimeout;
    searchInput.addEventListener('input', (e) => {
        clearTimeout(searchTimeout);
        searchTimeout = setTimeout(() => {
            performSearch(e.target.value);
        }, 300);
    });
});

// ===== Mobile Menu =====
document.addEventListener('DOMContentLoaded', () => {
    // Add mobile menu button if on small screen
    if (window.innerWidth <= 1024) {
        const topBar = document.querySelector('.top-bar');
        const menuBtn = document.createElement('button');
        menuBtn.className = 'mobile-menu-btn';
        menuBtn.innerHTML = '☰';
        menuBtn.style.cssText = `
            background: transparent;
            border: none;
            color: var(--text-secondary);
            font-size: 1.5rem;
            cursor: pointer;
            padding: 0.5rem;
            margin-right: 1rem;
        `;
        
        menuBtn.addEventListener('click', () => {
            const sidebar = document.querySelector('.sidebar');
            sidebar.classList.toggle('open');
        });
        
        topBar.insertBefore(menuBtn, topBar.firstChild);
        
        // Close sidebar when clicking outside
        document.addEventListener('click', (e) => {
            const sidebar = document.querySelector('.sidebar');
            const menuBtn = document.querySelector('.mobile-menu-btn');
            
            if (!sidebar.contains(e.target) && !menuBtn.contains(e.target)) {
                sidebar.classList.remove('open');
            }
        });
    }
});

// ===== Code Block Enhancements =====
document.addEventListener('DOMContentLoaded', () => {
    // Add line numbers to code blocks
    const codeBlocks = document.querySelectorAll('.code-block pre code');
    
    codeBlocks.forEach(code => {
        const lines = code.textContent.split('\n');
        if (lines.length > 5) {
            code.parentElement.classList.add('has-line-numbers');
        }
    });
});

// ===== Keyboard Navigation =====
document.addEventListener('keydown', (e) => {
    // Navigate sections with arrow keys when not in input
    if (document.activeElement.tagName === 'INPUT') return;
    
    const sections = Array.from(document.querySelectorAll('.section[id], .hero[id]'));
    const currentSection = sections.find(section => {
        const rect = section.getBoundingClientRect();
        return rect.top <= 100 && rect.bottom >= 100;
    });
    
    if (!currentSection) return;
    
    const currentIndex = sections.indexOf(currentSection);
    
    if (e.key === 'ArrowDown' && currentIndex < sections.length - 1) {
        e.preventDefault();
        sections[currentIndex + 1].scrollIntoView({ behavior: 'smooth' });
    } else if (e.key === 'ArrowUp' && currentIndex > 0) {
        e.preventDefault();
        sections[currentIndex - 1].scrollIntoView({ behavior: 'smooth' });
    }
});

// ===== Progress Indicator =====
document.addEventListener('DOMContentLoaded', () => {
    const progressBar = document.createElement('div');
    progressBar.className = 'progress-bar';
    progressBar.style.cssText = `
        position: fixed;
        top: 0;
        left: 0;
        width: 0%;
        height: 3px;
        background: linear-gradient(90deg, var(--primary), var(--secondary));
        z-index: 1000;
        transition: width 0.1s;
    `;
    document.body.appendChild(progressBar);
    
    window.addEventListener('scroll', () => {
        const winScroll = document.body.scrollTop || document.documentElement.scrollTop;
        const height = document.documentElement.scrollHeight - document.documentElement.clientHeight;
        const scrolled = (winScroll / height) * 100;
        progressBar.style.width = scrolled + '%';
    });
});

// ===== External Links =====
document.addEventListener('DOMContentLoaded', () => {
    // Open external links in new tab
    document.querySelectorAll('a[href^="http"]').forEach(link => {
        link.setAttribute('target', '_blank');
        link.setAttribute('rel', 'noopener noreferrer');
    });
});

// ===== Intersection Observer for Animations =====
document.addEventListener('DOMContentLoaded', () => {
    const observerOptions = {
        threshold: 0.1,
        rootMargin: '0px 0px -50px 0px'
    };
    
    const observer = new IntersectionObserver((entries) => {
        entries.forEach(entry => {
            if (entry.isIntersecting) {
                entry.target.style.opacity = '1';
                entry.target.style.transform = 'translateY(0)';
            }
        });
    }, observerOptions);
    
    // Observe feature cards
    document.querySelectorAll('.feature-card').forEach(card => {
        card.style.opacity = '0';
        card.style.transform = 'translateY(20px)';
        card.style.transition = 'opacity 0.5s, transform 0.5s';
        observer.observe(card);
    });
});

// ===== Table of Contents Generator =====
document.addEventListener('DOMContentLoaded', () => {
    // Add anchor links to headers
    document.querySelectorAll('h2[id], h3[id]').forEach(header => {
        const anchor = document.createElement('a');
        anchor.className = 'header-anchor';
        anchor.href = `#${header.id}`;
        anchor.innerHTML = '#';
        anchor.style.cssText = `
            margin-left: 0.5rem;
            color: var(--text-muted);
            text-decoration: none;
            opacity: 0;
            transition: opacity 0.2s;
        `;
        
        header.addEventListener('mouseenter', () => {
            anchor.style.opacity = '1';
        });
        
        header.addEventListener('mouseleave', () => {
            anchor.style.opacity = '0';
        });
        
        header.appendChild(anchor);
    });
});

// ===== Console Easter Egg =====
console.log('%c⚡ Pegasus Documentation', 'font-size: 24px; font-weight: bold; color: #6366f1;');
console.log('%cFast PEG parser for Odin', 'font-size: 14px; color: #94a3b8;');
console.log('%cRun "search(\\'term\\')" to search the docs', 'font-size: 12px; color: #64748b; font-style: italic;');

// Global search function for console
window.search = function(term) {
    const searchInput = document.querySelector('.search-input');
    if (searchInput) {
        searchInput.value = term;
        searchInput.focus();
        searchInput.dispatchEvent(new Event('input'));
        return `Searching for "${term}"...`;
    }
    return 'Search input not found';
};
